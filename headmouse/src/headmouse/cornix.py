"""Cornix LP (Vial) raw HID switch-matrix polling for hold-to-fine mode.

The Cornix LP exposes a Vial raw HID interface (vendor 0xE118, product 0x0001,
usage page 0xFF60, usage 0x61). Sending the 32-byte VIA GET_KEYBOARD_VALUE /
SWITCH_MATRIX_STATE request returns one bitmask byte per matrix row (bit = column).
Vial firmware can lock the VIA command set; when locked, the monitor first asks
the Vial unlock status, starts the unlock flow, and polls for the A+S combo while
leaving the matrix unpressed.
Polling runs on a background daemon thread so the 30 fps tracking loop never blocks
on BLE latency. Missing BLE connection, denied permissions, timeouts and malformed
replies only disable Cornix monitoring (with a one-time warning); the rest of
headmouse keeps working.
"""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any, Protocol

log = logging.getLogger(__name__)

CORNIX_VENDOR_ID = 0xE118
CORNIX_PRODUCT_ID = 0x0001
CORNIX_USAGE_PAGE = 0xFF60
CORNIX_USAGE = 0x61

REPORT_SIZE = 32
MATRIX_REQUEST_HEADER = b"\x02\x03"
MATRIX_RESPONSE_HEADER = b"\x02\x03"
MAX_MATRIX_ROWS = REPORT_SIZE - len(MATRIX_REQUEST_HEADER)  # 30 matrix bytes
MAX_MATRIX_COLS = 8
MATRIX_REQUEST = MATRIX_REQUEST_HEADER + bytes(REPORT_SIZE - len(MATRIX_REQUEST_HEADER))
# hidapi's macOS backend expects report ID 0 as the first byte of the write buffer.
HID_WRITE_PAYLOAD = b"\x00" + MATRIX_REQUEST
VIAL_COMMAND_PREFIX = 0xFE
VIAL_CMD_GET_UNLOCK_STATUS = 0x05
VIAL_CMD_UNLOCK_START = 0x06
VIAL_CMD_UNLOCK_POLL = 0x07
VIAL_UNLOCK_POLL_INTERVAL_SECONDS = 0.1
VIAL_LOCK_CHECK_INTERVAL_SECONDS = 1.0

DEFAULT_CORNIX_POLL_MS = 25.0
DEFAULT_CORNIX_HOLD_MS = 40.0
DEFAULT_CORNIX_ROW = 7
DEFAULT_CORNIX_COL = 5
HID_READ_TIMEOUT_MS = 120
# hidapi 0.16.0 on macOS blocks forever for read(timeout_ms=0), so drain reads must use a
# small positive timeout instead of 0.
DRAIN_READ_TIMEOUT_MS = 1
INITIAL_RECONNECT_DELAY_SECONDS = 0.1
MAX_RECONNECT_DELAY_SECONDS = 1.0
RECONNECT_DELAY_SECONDS = INITIAL_RECONNECT_DELAY_SECONDS
MAX_CONSECUTIVE_NO_RESPONSES = 3


class CornixError(RuntimeError):
    """Raw HID access to the Cornix LP failed."""


@dataclass(frozen=True)
class CornixCell:
    row: int
    col: int

    def label(self) -> str:
        return f"row {self.row} col {self.col}"


DEFAULT_FINE_KEY = CornixCell(DEFAULT_CORNIX_ROW, DEFAULT_CORNIX_COL)
DEFAULT_FINE_KEYS: tuple[CornixCell, ...] = (DEFAULT_FINE_KEY,)


@dataclass(frozen=True)
class CornixSettings:
    enabled: bool = True
    poll_ms: float = DEFAULT_CORNIX_POLL_MS
    hold_ms: float = DEFAULT_CORNIX_HOLD_MS
    fine_keys: tuple[CornixCell, ...] = DEFAULT_FINE_KEYS


def build_matrix_request() -> bytes:
    """The 32-byte VIA GET_KEYBOARD_VALUE / SWITCH_MATRIX_STATE request."""
    return MATRIX_REQUEST


def build_vial_request(command: int) -> bytes:
    """A 32-byte Vial raw HID request payload (``fe <command>`` padded with zeros)."""
    payload = bytes([VIAL_COMMAND_PREFIX, command])
    return payload + bytes(REPORT_SIZE - len(payload))


def parse_matrix_response(data: Any) -> bytes | None:
    """Extract the matrix state bytes from a raw HID input report.

    Returns ``None`` unless the report begins with the ``0x02, 0x03`` header.
    Several clients (for example CornixShow) may poll the same device; the reply
    carries the same state, so accepting any ``0x02, 0x03`` prefixed report is safe.
    """
    try:
        raw = bytes(data)
    except (TypeError, ValueError):
        return None
    if len(raw) < len(MATRIX_RESPONSE_HEADER) + 1:
        return None
    if not raw.startswith(MATRIX_RESPONSE_HEADER):
        return None
    return raw[len(MATRIX_RESPONSE_HEADER) :]


def _to_bytes(data: Any) -> bytes | None:
    try:
        return bytes(data)
    except (TypeError, ValueError):
        return None


@dataclass(frozen=True)
class VialUnlockStatus:
    """Decoded reply to Vial's get-unlock-status command (``fe 05``)."""

    unlocked: bool
    in_progress: bool = False
    combo: tuple[CornixCell, ...] = ()


def parse_unlock_status(data: Any) -> VialUnlockStatus | None:
    """Parse a Vial get-unlock-status reply.

    Bytes are ``[unlocked, in_progress, row, col, row, col, ..., 0xff, 0xff, ...]``.
    The cell pairs from byte 2 describe the unlock combo in Vial layout coordinates.
    """
    raw = _to_bytes(data)
    if raw is None or len(raw) < 2:
        return None
    cells: list[CornixCell] = []
    for i in range(2, len(raw) - 1, 2):
        row, col = raw[i], raw[i + 1]
        if row == 0xFF or col == 0xFF:
            break
        if row >= MAX_MATRIX_ROWS or col >= MAX_MATRIX_COLS:
            break
        cells.append(CornixCell(row, col))
    return VialUnlockStatus(
        unlocked=bool(raw[0]),
        in_progress=bool(raw[1]),
        combo=tuple(cells),
    )


def parse_unlock_poll(data: Any) -> bool | None:
    """Decoded unlocked flag from a Vial unlock-poll reply (``fe 07``)."""
    raw = _to_bytes(data)
    if raw is None or len(raw) < 1:
        return None
    return bool(raw[0])


KNOWN_VIAL_KEY_NAMES: dict[CornixCell, str] = {
    CornixCell(1, 1): "A",
    CornixCell(1, 2): "S",
}
DEFAULT_UNLOCK_COMBO_NAMES = ("A", "S")


def unlock_combo_names(combo: tuple[CornixCell, ...]) -> tuple[str, ...]:
    if not combo:
        return DEFAULT_UNLOCK_COMBO_NAMES
    return tuple(KNOWN_VIAL_KEY_NAMES.get(cell, cell.label()) for cell in combo)


def format_unlock_combo(combo: tuple[CornixCell, ...], *, joiner: str = " + ") -> str:
    """Human-readable unlock combo; falls back to A + S when cells are unknown."""
    return joiner.join(unlock_combo_names(combo))


def is_cell_pressed(matrix: bytes, cell: CornixCell) -> bool:
    """Whether ``cell`` is pressed in a row-bitmask matrix state."""
    if cell.row < 0 or cell.col < 0 or cell.col >= MAX_MATRIX_COLS:
        return False
    if cell.row >= len(matrix):
        return False
    return bool(matrix[cell.row] & (1 << cell.col))


def is_fine_key_pressed(matrix: bytes, fine_keys: tuple[CornixCell, ...]) -> bool:
    return any(is_cell_pressed(matrix, cell) for cell in fine_keys)


def pressed_cells_in_matrix(
    matrix: bytes, *, max_rows: int = MAX_MATRIX_ROWS, max_cols: int = MAX_MATRIX_COLS
) -> tuple[CornixCell, ...]:
    """All pressed cells in a matrix state, in row-major order."""
    cells: list[CornixCell] = []
    for row, value in enumerate(matrix[:max_rows]):
        if not value:
            continue
        for col in range(max_cols):
            if value & (1 << col):
                cells.append(CornixCell(row, col))
    return tuple(cells)


class CornixTransport(Protocol):
    """Low-level raw HID transport (injectable for unit tests)."""

    def open(self) -> None: ...

    def read_matrix(self) -> bytes | None: ...

    def vial_command(self, command: int, *, wait_for_response: bool = True) -> bytes | None: ...

    def close(self) -> None: ...


class HidCornixTransport:
    """macOS IOKit HID access through hidapi (``hidapi`` Python package)."""

    def __init__(
        self,
        *,
        timeout_ms: int = HID_READ_TIMEOUT_MS,
        hid_module: Any | None = None,
    ):
        self._timeout_ms = timeout_ms
        self._hid_module = hid_module
        self._device: Any | None = None

    def open(self) -> None:
        hid = self._hid_module
        if hid is None:
            try:
                import hid as hid_module
            except Exception as e:  # pragma: no cover - dependency is declared
                raise CornixError(f"hidapi is unavailable: {e}") from e
            hid = hid_module
            self._hid_module = hid
        try:
            infos = hid.enumerate(CORNIX_VENDOR_ID, CORNIX_PRODUCT_ID)
        except Exception as e:
            raise CornixError(f"cannot enumerate HID devices: {e}") from e
        match = next(
            (
                info
                for info in infos or ()
                if info.get("usage_page") == CORNIX_USAGE_PAGE
                and info.get("usage") == CORNIX_USAGE
            ),
            None,
        )
        if match is None:
            raise CornixError(
                "Cornix LP raw HID interface not found (is the BLE connection up?)"
            )
        device = hid.device()
        try:
            device.open_path(match["path"])
        except Exception as e:
            raise CornixError(
                f"cannot open Cornix LP raw HID (Input Monitoring permission?): {e}"
            ) from e
        self._device = device

    def _send_report(self, payload: bytes) -> None:
        if self._device is None:
            raise CornixError("Cornix raw HID device is not open")
        try:
            written = self._device.write(b"\x00" + payload)
        except Exception as e:
            raise CornixError(f"raw HID write failed: {e}") from e
        if written is None or written < 0:
            detail = ""
            try:
                detail = str(self._device.error())
            except Exception:  # pragma: no cover - defensive
                pass
            raise CornixError(f"raw HID write failed: {detail or 'unknown error'}")

    def read_matrix(self) -> bytes | None:
        if self._device is None:
            raise CornixError("Cornix raw HID device is not open")
        # Reports from another client (for example CornixShow) may still be queued.
        # Discard anything that is already waiting before sending a new request.
        self._drain_pending()
        self._send_report(MATRIX_REQUEST)
        deadline = time.monotonic() + max(0.001, self._timeout_ms / 1000.0)
        latest: bytes | None = None
        while latest is None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None
            wait_ms = max(1, int(max(0.0, remaining) * 1000))
            try:
                data = self._device.read(REPORT_SIZE, timeout_ms=wait_ms)
            except Exception as e:
                raise CornixError(f"raw HID read failed: {e}") from e
            if not data:
                return None
            matrix = parse_matrix_response(data)
            if matrix is not None:
                latest = matrix
            # A reply for another Vial command (or a malformed report): ignore it and
            # keep waiting briefly for our SWITCH_MATRIX_STATE response.
        # Multiple matrix replies may be queued (for example our request and one from
        # CornixShow). Consume the rest of the queue and keep the newest state.
        while True:
            try:
                data = self._device.read(REPORT_SIZE, timeout_ms=DRAIN_READ_TIMEOUT_MS)
            except Exception as e:
                raise CornixError(f"raw HID read failed: {e}") from e
            if not data:
                return latest
            matrix = parse_matrix_response(data)
            if matrix is not None:
                latest = matrix

    def vial_command(self, command: int, *, wait_for_response: bool = True) -> bytes | None:
        """Send a Vial raw HID command and optionally wait for its reply."""
        if self._device is None:
            raise CornixError("Cornix raw HID device is not open")
        self._drain_pending()
        self._send_report(build_vial_request(command))
        if not wait_for_response:
            return None
        deadline = time.monotonic() + max(0.001, self._timeout_ms / 1000.0)
        response: bytes | None = None
        while response is None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None
            wait_ms = max(1, int(max(0.0, remaining) * 1000))
            try:
                data = self._device.read(REPORT_SIZE, timeout_ms=wait_ms)
            except Exception as e:
                raise CornixError(f"raw HID read failed: {e}") from e
            if not data:
                return None
            raw = bytes(data)
            if raw.startswith(MATRIX_RESPONSE_HEADER):
                # Another client's SWITCH_MATRIX_STATE broadcast; keep waiting for Vial.
                continue
            response = raw
        # Clear any extra replies so they do not leak into the next request.
        while True:
            try:
                data = self._device.read(REPORT_SIZE, timeout_ms=DRAIN_READ_TIMEOUT_MS)
            except Exception as e:
                raise CornixError(f"raw HID read failed: {e}") from e
            if not data:
                return response

    def _drain_pending(self) -> None:
        while True:
            try:
                data = self._device.read(REPORT_SIZE, timeout_ms=DRAIN_READ_TIMEOUT_MS)
            except Exception as e:
                raise CornixError(f"raw HID read failed: {e}") from e
            if not data:
                return

    def close(self) -> None:
        device, self._device = self._device, None
        if device is not None:
            try:
                device.close()
            except Exception:  # pragma: no cover - defensive
                pass


class CornixMonitor:
    """Polls the Cornix LP switch matrix on a background daemon thread."""

    def __init__(
        self,
        settings: CornixSettings | None = None,
        *,
        transport_factory: Callable[[], CornixTransport] = HidCornixTransport,
        clock: Callable[[], float] = time.monotonic,
        reconnect_delay: float = RECONNECT_DELAY_SECONDS,
        max_reconnect_delay: float = MAX_RECONNECT_DELAY_SECONDS,
    ):
        self._settings = settings or CornixSettings()
        self._transport_factory = transport_factory
        self._clock = clock
        self._reconnect_delay = max(0.001, reconnect_delay)
        self._max_reconnect_delay = max(self._reconnect_delay, max_reconnect_delay)

        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._wake = threading.Event()
        self._thread: threading.Thread | None = None
        self._started = False
        self._transport: CornixTransport | None = None
        self._pressed = False
        self._pressed_since: float | None = None
        self._fine_eligible = True
        self._matrix: bytes | None = None
        self._warning: str | None = None
        self._failing = False
        self._no_response_count = 0
        self._failure_count = 0
        self._next_retry_at = 0.0
        self._locked = False
        self._unlock_combo: tuple[CornixCell, ...] = ()
        self._vial_checked = False
        self._unlock_started = False
        self._next_lock_check_at = 0.0
        self._next_unlock_poll_at = 0.0

    @property
    def settings(self) -> CornixSettings:
        return self._settings

    @property
    def pressed(self) -> bool:
        with self._lock:
            return self._pressed

    @property
    def locked(self) -> bool:
        with self._lock:
            return self._locked

    @property
    def unlock_combo(self) -> tuple[CornixCell, ...]:
        with self._lock:
            return self._unlock_combo

    @property
    def unlock_hint(self) -> str:
        with self._lock:
            combo = self._unlock_combo
        return format_unlock_combo(combo)

    @property
    def fine_due(self) -> bool:
        """Whether the fine key has been held for ``hold_ms`` since it was first seen.

        The press start timestamp is recorded by the polling thread (monotonic clock) at
        the first poll that observes the key down. The controller only reads this property,
        so it does not add a tracking-frame delay to the hold threshold.
        """
        with self._lock:
            if not self._fine_eligible or not self._pressed or self._pressed_since is None:
                return False
            held_ms = (self._clock() - self._pressed_since) * 1000.0
            return held_ms >= self._settings.hold_ms

    def set_fine_eligible(self, eligible: bool) -> None:
        """Allow or suppress fine mode; suppressing clears the hold timer.

        While fine mode is not allowed (paused, calibrating, no face, dark pause), polls
        never arm the hold timer. When it becomes eligible again, the next poll that still
        sees the key held starts a fresh hold timer.
        """
        with self._lock:
            self._fine_eligible = bool(eligible)
            if not self._fine_eligible:
                self._pressed_since = None

    @property
    def matrix(self) -> bytes | None:
        with self._lock:
            return self._matrix

    @property
    def warning(self) -> str | None:
        with self._lock:
            return self._warning

    @property
    def running(self) -> bool:
        t = self._thread
        return t is not None and t.is_alive()

    def status_label(self) -> str:
        if not self._settings.enabled:
            return "Cornix: off"
        with self._lock:
            warning = self._warning
            pressed = self._pressed
            locked = self._locked
        if warning:
            return f"⚠️ Cornix: on ({warning})"
        if locked:
            return "Cornix: locked"
        if pressed:
            return "Cornix: on (fine key pressed)"
        return "Cornix: on"

    # ------------------------------------------------------------------ lifecycle
    def start(self) -> None:
        with self._lock:
            self._started = True
        if self._settings.enabled:
            self._start_thread()

    def configure(self, settings: CornixSettings) -> None:
        old_settings = self._settings
        old_enabled = old_settings.enabled
        self._settings = settings
        if settings != old_settings:
            with self._lock:
                self._pressed_since = None
                self._no_response_count = 0
        if not settings.enabled:
            self._stop_thread()
            self._close_transport()
            with self._lock:
                self._pressed = False
                self._pressed_since = None
                self._matrix = None
                self._warning = None
                self._failing = False
                self._no_response_count = 0
                self._failure_count = 0
                self._next_retry_at = 0.0
                self._locked = False
                self._unlock_combo = ()
                self._vial_checked = False
                self._unlock_started = False
                self._next_lock_check_at = 0.0
                self._next_unlock_poll_at = 0.0
            return
        if not old_enabled and self._started and not self.running:
            self._start_thread()
        self._wake.set()

    def close(self) -> None:
        with self._lock:
            self._started = False
        self._stop_thread()
        self._close_transport()
        with self._lock:
            self._pressed = False
            self._pressed_since = None
            self._matrix = None
            self._no_response_count = 0
            self._locked = False
            self._unlock_combo = ()
            self._vial_checked = False
            self._unlock_started = False
            self._next_lock_check_at = 0.0
            self._next_unlock_poll_at = 0.0

    def _stop_thread(self) -> None:
        self._stop.set()
        self._wake.set()
        t = self._thread
        if t is not None and t is not threading.current_thread():
            t.join(timeout=1.5)
        self._thread = None

    def _start_thread(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self._stop.clear()
        self._wake.clear()
        self._thread = threading.Thread(
            target=self._run, name="headmouse-cornix", daemon=True
        )
        self._thread.start()

    def _close_transport(self) -> None:
        transport, self._transport = self._transport, None
        if transport is not None:
            try:
                transport.close()
            except Exception:
                log.debug("could not close Cornix transport", exc_info=True)

    def _run(self) -> None:
        try:
            while not self._stop.is_set():
                settings = self._settings
                if not settings.enabled:
                    self._wake.wait(timeout=0.5)
                    self._wake.clear()
                    continue
                started_at = self._clock()
                with self._lock:
                    should_poll = (
                        started_at >= self._next_retry_at
                        and started_at >= self._next_unlock_poll_at
                    )
                if should_poll:
                    self._poll_once()
                delay = self._poll_delay(started_at)
                if delay <= 0.0:
                    continue
                self._wake.wait(timeout=delay)
                self._wake.clear()
        finally:
            self._close_transport()

    def _poll_delay(self, started_at: float) -> float:
        """Delay until the next poll, measured from the start of the previous poll."""
        now = self._clock()
        with self._lock:
            next_retry_at = self._next_retry_at
            next_unlock_poll_at = self._next_unlock_poll_at
            locked = self._locked
        if locked and next_unlock_poll_at > now:
            return max(0.0, next_unlock_poll_at - now)
        if self._transport is None and next_retry_at > now:
            return max(0.0, next_retry_at - now)
        period = max(0.0, self._settings.poll_ms / 1000.0)
        elapsed = max(0.0, now - started_at)
        return max(0.0, period - elapsed)

    # ------------------------------------------------------------------ polling
    def _poll_once(self) -> None:
        """Poll the matrix once or advance the Vial unlock flow.

        Safe to call directly from tests.
        """
        poll_started = self._clock()
        settings = self._settings
        if not settings.enabled:
            self._set_pressed(False, None)
            self._close_transport()
            with self._lock:
                self._no_response_count = 0
                self._failure_count = 0
                self._failing = False
                self._warning = None
                self._next_retry_at = 0.0
                self._locked = False
                self._unlock_combo = ()
                self._vial_checked = False
                self._unlock_started = False
                self._next_lock_check_at = 0.0
                self._next_unlock_poll_at = 0.0
            return

        transport = self._transport
        if transport is None:
            try:
                transport = self._transport_factory()
                transport.open()
            except Exception as e:
                if transport is not None:
                    try:
                        transport.close()
                    except Exception:
                        pass
                self._record_failure("not connected", str(e) or type(e).__name__)
                return
            self._transport = transport
            with self._lock:
                self._vial_checked = False
                self._locked = False
                self._unlock_started = False
                self._next_lock_check_at = 0.0
                self._next_unlock_poll_at = 0.0
                self._no_response_count = 0
                self._pressed = False
                self._pressed_since = None
                self._matrix = None

        if self._locked:
            if not self._poll_locked(transport, poll_started):
                return

        vial_command = getattr(transport, "vial_command", None)
        if vial_command is None:
            # Minimal injectable transports without Vial support are treated as unlocked.
            with self._lock:
                self._vial_checked = True
                self._next_lock_check_at = 0.0
                self._locked = False
        else:
            now = self._clock()
            with self._lock:
                checked = self._vial_checked
                next_check = self._next_lock_check_at
            if not checked or (next_check > 0.0 and now >= next_check):
                try:
                    raw = vial_command(VIAL_CMD_GET_UNLOCK_STATUS, wait_for_response=True)
                except Exception as e:
                    self._record_failure("connection lost", str(e) or type(e).__name__)
                    return
                if raw is None:
                    self._note_no_response("raw HID returned no unlock status response")
                    return
                status = parse_unlock_status(raw)
                if status is None:
                    self._note_no_response("invalid unlock status response")
                    return
                self._mark_healthy()
                if not status.unlocked:
                    self._enter_locked(transport, status.combo, poll_started)
                    return
                now = self._clock()
                with self._lock:
                    self._vial_checked = True
                    self._locked = False
                    self._unlock_started = False
                    if status.combo:
                        self._unlock_combo = status.combo
                    self._next_lock_check_at = now + VIAL_LOCK_CHECK_INTERVAL_SECONDS
                    self._next_unlock_poll_at = 0.0

        try:
            matrix = transport.read_matrix()
        except Exception as e:
            self._record_failure("connection lost", str(e) or type(e).__name__)
            return

        if matrix is None:
            self._note_no_response()
            return

        try:
            matrix_bytes = bytes(matrix)
        except (TypeError, ValueError):
            self._record_failure("invalid response", f"unexpected matrix payload {matrix!r}")
            return
        if not matrix_bytes:
            self._record_failure("invalid response", "empty matrix payload")
            return

        pressed = is_fine_key_pressed(matrix_bytes, settings.fine_keys)
        now = self._clock()
        with self._lock:
            if pressed and self._fine_eligible:
                if not self._pressed or self._pressed_since is None:
                    self._pressed_since = now
            else:
                self._pressed_since = None
            self._matrix = matrix_bytes
            self._pressed = pressed
            was_failing = self._failing
            self._failing = False
            self._no_response_count = 0
            self._failure_count = 0
            self._warning = None
            self._next_retry_at = 0.0
            self._locked = False
            self._unlock_started = False
            self._next_unlock_poll_at = 0.0
        if was_failing:
            log.info("Cornix LP raw HID monitor recovered")

    def _poll_locked(self, transport: CornixTransport, poll_started: float) -> bool:
        """Advance the Vial unlock flow; return True once unlocked and ready for matrix."""
        if not self._unlock_started and not self._start_unlock(transport, poll_started):
            return False
        vial_command = getattr(transport, "vial_command", None)
        if vial_command is None:
            with self._lock:
                self._locked = False
                self._unlock_started = False
                self._next_unlock_poll_at = 0.0
            return True
        try:
            raw = vial_command(VIAL_CMD_UNLOCK_POLL, wait_for_response=True)
        except Exception as e:
            self._record_failure("connection lost", str(e) or type(e).__name__)
            return False
        if raw is None:
            with self._lock:
                self._next_unlock_poll_at = (
                    poll_started + VIAL_UNLOCK_POLL_INTERVAL_SECONDS
                )
            self._note_no_response("raw HID returned no unlock poll response")
            return False
        unlocked = parse_unlock_poll(raw)
        if unlocked is None:
            with self._lock:
                self._next_unlock_poll_at = (
                    poll_started + VIAL_UNLOCK_POLL_INTERVAL_SECONDS
                )
            self._note_no_response("invalid unlock poll response")
            return False
        if not unlocked:
            with self._lock:
                self._pressed = False
                self._pressed_since = None
                self._matrix = None
                self._next_unlock_poll_at = (
                    poll_started + VIAL_UNLOCK_POLL_INTERVAL_SECONDS
                )
            return False
        now = self._clock()
        with self._lock:
            self._locked = False
            self._unlock_started = False
            self._next_unlock_poll_at = 0.0
            self._vial_checked = True
            self._next_lock_check_at = now + VIAL_LOCK_CHECK_INTERVAL_SECONDS
            self._pressed = False
            self._pressed_since = None
            self._matrix = None
            self._no_response_count = 0
        log.info("Cornix LP Vial unlocked; resuming switch-matrix polling")
        return True

    def _start_unlock(self, transport: CornixTransport, poll_started: float) -> bool:
        vial_command = getattr(transport, "vial_command", None)
        if vial_command is not None:
            try:
                vial_command(VIAL_CMD_UNLOCK_START, wait_for_response=False)
            except Exception as e:
                self._record_failure("connection lost", str(e) or type(e).__name__)
                return False
        with self._lock:
            self._unlock_started = True
            self._next_unlock_poll_at = (
                poll_started + VIAL_UNLOCK_POLL_INTERVAL_SECONDS
            )
            hint = format_unlock_combo(self._unlock_combo)
        log.info("Cornix LP is locked; hold %s to unlock", hint)
        return True

    def _enter_locked(
        self,
        transport: CornixTransport,
        combo: tuple[CornixCell, ...],
        poll_started: float,
    ) -> None:
        with self._lock:
            first = not self._locked
            self._locked = True
            self._unlock_combo = combo
            self._unlock_started = False
            self._pressed = False
            self._pressed_since = None
            self._matrix = None
            self._next_unlock_poll_at = 0.0
        if first:
            self._start_unlock(transport, poll_started)

    def _note_no_response(self, detail: str = "raw HID returned no matrix response") -> None:
        with self._lock:
            self._no_response_count += 1
            misses = self._no_response_count
        if misses < MAX_CONSECUTIVE_NO_RESPONSES:
            # A single missed reply (or two) is usually a BLE/CornixShow hiccup:
            # keep the connection and hold timer alive and retry on the next poll.
            return
        self._record_failure("no response", detail)

    def _mark_healthy(self) -> None:
        with self._lock:
            was_failing = self._failing
            self._failing = False
            self._no_response_count = 0
            self._failure_count = 0
            self._warning = None
            self._next_retry_at = 0.0
        if was_failing:
            log.info("Cornix LP raw HID monitor recovered")

    def _set_pressed(self, pressed: bool, matrix: bytes | None) -> None:
        with self._lock:
            self._pressed = pressed
            self._pressed_since = None
            self._matrix = matrix
            self._no_response_count = 0

    def _record_failure(self, short: str, detail: str) -> None:
        now = self._clock()
        with self._lock:
            self._pressed = False
            self._pressed_since = None
            self._matrix = None
            self._no_response_count = 0
            self._locked = False
            self._unlock_combo = ()
            self._vial_checked = False
            self._unlock_started = False
            self._next_lock_check_at = 0.0
            self._next_unlock_poll_at = 0.0
            self._warning = short
            first = not self._failing
            self._failing = True
            self._failure_count += 1
            exponent = min(self._failure_count - 1, 30)
            delay = min(
                self._reconnect_delay * (2**exponent),
                self._max_reconnect_delay,
            )
            self._next_retry_at = now + delay
        self._close_transport()
        if first:
            log.warning(
                "Cornix LP raw HID monitor unavailable (%s): %s; Cornix fine mode is "
                "disabled until it reconnects (other features keep working)",
                short,
                detail,
            )
