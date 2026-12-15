"""Cornix LP raw HID monitoring, hold-to-fine mode, config, menu, and safety tests."""

from __future__ import annotations

import logging
import time
from dataclasses import replace

import pytest

from conftest import SCREEN
from headmouse.config import (
    Config,
    ConfigError,
    CornixConfig,
    Overrides,
    config_from_dict,
    load_config,
    save_cornix_fine_keys,
    write_config,
)
from headmouse.controller import FACE_LOST_TIMEOUT, State
from headmouse.cornix import (
    CornixCell,
    CornixError,
    CornixMonitor,
    CornixSettings,
    HidCornixTransport,
    build_matrix_request,
    is_cell_pressed,
    is_fine_key_pressed,
    parse_matrix_response,
    pressed_cells_in_matrix,
)
from headmouse.mapping import Calibration
from headmouse.pose import Pose

W, H = SCREEN.width, SCREEN.height
CENTER = ((W - 1) / 2, (H - 1) / 2)
YAW_0_1_X = 0.5 * (W - 1) + (0.1 / 0.35) / 2 * (W - 1)
FINE = CornixCell(7, 5)


def matrix_with(*cells: tuple[int, int], rows: int = 30) -> bytes:
    data = [0] * rows
    for row, col in cells:
        data[row] |= 1 << col
    return bytes(data)


def _fast_config(**kwargs):
    from headmouse.config import OneEuroConfig

    base = dict(
        gain_x=1.0,
        gain_y=1.0,
        one_euro=OneEuroConfig(min_cutoff=100.0, beta=0.0),
        calibration=Calibration(),
    )
    base.update(kwargs)
    return Config(**base)


class FakeCornixMonitor:
    def __init__(self, *, label: str = "Cornix: on"):
        self.pressed = False
        self.running = True
        self._label = label
        self.configured: list[CornixSettings] = []
        self.closed = False
        self.started = 0

    def start(self) -> None:
        self.started += 1
        self.running = True

    def configure(self, settings: CornixSettings) -> None:
        self.configured.append(settings)

    def close(self) -> None:
        self.closed = True
        self.running = False

    def status_label(self) -> str:
        return self._label


class ScriptedTransport:
    def __init__(self, results=None, *, open_error=None):
        self.results = list(results) if results is not None else []
        self.open_error = open_error
        self.opened = 0
        self.closed = 0

    def open(self) -> None:
        if self.open_error is not None:
            raise self.open_error
        self.opened += 1

    def read_matrix(self):
        if not self.results:
            return None
        item = self.results.pop(0)
        if isinstance(item, BaseException):
            raise item
        return item

    def close(self) -> None:
        self.closed += 1


class FixedTransport:
    def __init__(self, matrix):
        self.matrix = matrix
        self.closed = 0

    def open(self) -> None:
        pass

    def read_matrix(self):
        return self.matrix

    def close(self) -> None:
        self.closed += 1


# --- pure protocol / matrix helpers -----------------------------------------


def test_build_matrix_request_matches_via_switch_matrix_state():
    req = build_matrix_request()
    assert req == bytes([0x02, 0x03]) + bytes(30)
    assert len(req) == 32


def test_parse_matrix_response_accepts_only_the_0x02_0x03_header():
    matrix = matrix_with((7, 5))
    raw = b"\x02\x03" + matrix
    assert parse_matrix_response(raw) == matrix
    assert parse_matrix_response(list(raw)) == matrix
    assert parse_matrix_response(b"\x01\x03" + matrix) is None
    assert parse_matrix_response(b"\x02\x03") is None
    assert parse_matrix_response(b"\x02") is None
    assert parse_matrix_response(b"") is None
    assert parse_matrix_response(None) is None


def test_cell_press_detection_and_multiple_fine_keys():
    matrix = matrix_with((7, 5), (0, 1))
    assert is_cell_pressed(matrix, FINE)
    assert is_cell_pressed(matrix, CornixCell(0, 1))
    assert not is_cell_pressed(matrix, CornixCell(7, 4))
    assert not is_cell_pressed(matrix, CornixCell(29, 0))
    assert not is_cell_pressed(matrix, CornixCell(7, 8))  # out of column range
    assert not is_cell_pressed(matrix, CornixCell(30, 0))  # short matrix
    assert is_fine_key_pressed(matrix, (FINE,))
    assert is_fine_key_pressed(matrix, (CornixCell(0, 1), CornixCell(2, 2)))
    assert not is_fine_key_pressed(bytes(30), (FINE,))
    assert pressed_cells_in_matrix(matrix) == (CornixCell(0, 1), FINE)
    assert pressed_cells_in_matrix(bytes(30)) == ()


# --- raw HID transport -------------------------------------------------------


class FakeHidDevice:
    def __init__(self, reads, *, write_ret=33):
        self.reads = list(reads)
        self.write_ret = write_ret
        self.written: list[bytes] = []
        self.closed = False
        self.opened_path = None

    def open_path(self, path):
        self.opened_path = path

    def write(self, payload):
        self.written.append(bytes(payload))
        return self.write_ret

    def read(self, size, timeout_ms=0):
        if not self.reads:
            return []
        return self.reads.pop(0)

    def error(self):
        return "simulated error"

    def close(self):
        self.closed = True


class FakeHidModule:
    def __init__(self, infos, device):
        self.infos = infos
        self._device = device

    def enumerate(self, vendor_id, product_id):
        assert (vendor_id, product_id) == (0xE118, 0x0001)
        return list(self.infos)

    def device(self):
        return self._device


def test_hid_transport_filters_usage_page_writes_33_byte_report_and_parses_reply():
    matrix = matrix_with((7, 5))
    device = FakeHidDevice([list(b"\x02\x03" + matrix)])
    info = {"path": b"/raw", "usage_page": 0xFF60, "usage": 0x61}
    hid = FakeHidModule([{"path": b"/other", "usage_page": 1, "usage": 6}, info], device)
    transport = HidCornixTransport(hid_module=hid)
    transport.open()
    assert transport.read_matrix() == matrix
    assert device.opened_path == b"/raw"
    assert device.written == [b"\x00\x02\x03" + bytes(30)]
    assert len(device.written[0]) == 33
    transport.close()
    assert device.closed


def test_hid_transport_skips_unrelated_reports_until_matrix_response_or_timeout():
    matrix = matrix_with((0, 0))
    device = FakeHidDevice(
        [[0x01, 0x02, 0x03], [0x02, 0x03] + list(matrix)]
    )
    info = {"path": b"/raw", "usage_page": 0xFF60, "usage": 0x61}
    transport = HidCornixTransport(hid_module=FakeHidModule([info], device), timeout_ms=500)
    transport.open()
    assert transport.read_matrix() == matrix

    # All replies are unrelated / invalid: return None instead of a wrong matrix.
    bad_device = FakeHidDevice([[0x09, 0x09, 0x09], [0x02, 0x04, 0x00]])
    bad = HidCornixTransport(
        hid_module=FakeHidModule([info], bad_device), timeout_ms=1
    )
    bad.open()
    assert bad.read_matrix() is None


def test_hid_transport_reports_missing_device_write_failure_and_no_response():
    device = FakeHidDevice([])
    no_device = HidCornixTransport(hid_module=FakeHidModule([], device))
    with pytest.raises(CornixError, match="not found"):
        no_device.open()

    info = {"path": b"/raw", "usage_page": 0xFF60, "usage": 0x61}
    failing = HidCornixTransport(
        hid_module=FakeHidModule([info], FakeHidDevice([], write_ret=-1))
    )
    failing.open()
    with pytest.raises(CornixError, match="write failed"):
        failing.read_matrix()

    silent = HidCornixTransport(hid_module=FakeHidModule([info], FakeHidDevice([])))
    silent.open()
    assert silent.read_matrix() is None


# --- monitor behavior --------------------------------------------------------


def test_monitor_detects_press_and_release_without_thread():
    pressed_matrix = matrix_with((7, 5))
    transport = ScriptedTransport([pressed_matrix, bytes(30)])
    monitor = CornixMonitor(CornixSettings(), transport_factory=lambda: transport)
    assert monitor.status_label() == "Cornix: on"
    monitor._poll_once()
    assert monitor.pressed is True
    assert monitor.matrix == pressed_matrix
    assert monitor.warning is None
    assert "pressed" in monitor.status_label()
    monitor._poll_once()
    assert monitor.pressed is False
    assert monitor.matrix == bytes(30)


def test_monitor_supports_multiple_fine_keys():
    settings = CornixSettings(fine_keys=(CornixCell(0, 1), CornixCell(6, 0)))
    transport = ScriptedTransport([matrix_with((6, 0)), matrix_with((7, 5))])
    monitor = CornixMonitor(settings, transport_factory=lambda: transport)
    monitor._poll_once()
    assert monitor.pressed is True
    monitor._poll_once()
    assert monitor.pressed is False


def test_monitor_warns_once_per_outage_and_recovers(caplog):
    pressed = matrix_with((7, 5))
    attempts = []
    transports = []

    def factory():
        attempts.append(1)
        if len(attempts) <= 2:
            raise CornixError("Cornix LP raw HID interface not found")
        t = ScriptedTransport([pressed])
        transports.append(t)
        return t

    monitor = CornixMonitor(
        CornixSettings(), transport_factory=factory, reconnect_delay=1.0
    )
    with caplog.at_level(logging.WARNING, logger="headmouse.cornix"):
        monitor._poll_once()
        assert monitor.pressed is False
        assert monitor.warning == "not connected"
        assert monitor.status_label().startswith("⚠️ Cornix: on")
        monitor._poll_once()
        warnings = [r for r in caplog.records if r.levelno == logging.WARNING]
        assert len(warnings) == 1

    # Recovery clears the warning and accepts the matrix.
    monitor._poll_once()
    assert monitor.warning is None
    assert monitor.pressed is True
    assert monitor.status_label() == "Cornix: on (fine key pressed)"

    # A later disconnect warns again (one warning for the new outage).
    transports[-1].results = [RuntimeError("BLE link lost")]
    with caplog.at_level(logging.WARNING, logger="headmouse.cornix"):
        monitor._poll_once()
    assert monitor.pressed is False
    assert monitor.warning == "connection lost"
    assert len([r for r in caplog.records if r.levelno == logging.WARNING]) == 2


@pytest.mark.parametrize(
    "result,expected_warning",
    [
        (None, "no response"),
        (b"", "invalid response"),
        (object(), "invalid response"),
        (RuntimeError("disconnected"), "connection lost"),
    ],
)
def test_monitor_handles_no_response_invalid_response_and_errors(
    result, expected_warning
):
    transport = ScriptedTransport([result])
    monitor = CornixMonitor(
        CornixSettings(), transport_factory=lambda: transport, reconnect_delay=1.0
    )
    monitor._poll_once()  # never raises
    assert monitor.pressed is False
    assert monitor.warning == expected_warning
    assert transport.closed >= 1


def test_monitor_open_failure_closes_partial_transport():
    transport = ScriptedTransport([], open_error=OSError("permission denied"))
    monitor = CornixMonitor(CornixSettings(), transport_factory=lambda: transport)
    monitor._poll_once()
    assert monitor.warning == "not connected"
    assert monitor.pressed is False


def test_monitor_background_thread_polls_reconnects_and_closes():
    pressed = matrix_with((7, 5))
    first = ScriptedTransport([None])
    second = FixedTransport(pressed)
    plan = [first, second]

    def factory():
        return plan.pop(0)

    monitor = CornixMonitor(
        CornixSettings(poll_ms=5.0),
        transport_factory=factory,
        reconnect_delay=0.01,
    )
    monitor.start()
    try:
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline and not (
            monitor.pressed and monitor.warning is None
        ):
            time.sleep(0.01)
        assert monitor.pressed is True
        assert monitor.warning is None
        assert monitor.running
        assert first.closed >= 1
    finally:
        monitor.close()
    assert not monitor.running
    assert second.closed >= 1
    assert monitor.pressed is False


def test_monitor_configure_disables_and_reenables_polling():
    pressed = matrix_with((7, 5))
    monitor = CornixMonitor(
        CornixSettings(), transport_factory=lambda: FixedTransport(pressed)
    )
    monitor.start()
    deadline = time.monotonic() + 3.0
    while time.monotonic() < deadline and not monitor.pressed:
        time.sleep(0.01)
    assert monitor.pressed is True

    monitor.configure(CornixSettings(enabled=False))
    assert monitor.running is False
    assert monitor.pressed is False
    assert monitor.status_label() == "Cornix: off"

    monitor.configure(CornixSettings(enabled=True, poll_ms=5.0))
    deadline = time.monotonic() + 3.0
    while time.monotonic() < deadline and not monitor.pressed:
        time.sleep(0.01)
    assert monitor.pressed is True
    monitor.close()


# --- controller integration: hold, release, OR ------------------------------


def _hold_cornix(ctrl, sim, monitor, frames=5, pose=None):
    monitor.pressed = True
    last = None
    for _ in range(frames):
        last = sim.frame(pose or Pose(0.0, 0.0))
    return last


def test_cornix_hold_starts_fine_mode_after_hold_ms(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    anchor_cursor = cursor.position()

    monitor.pressed = True
    for _ in range(4):  # 100 ms elapsed after the first observed frame (< 120 ms)
        sim.frame(Pose(0.0, 0.0))
        assert not ctrl.fine_active
    assert not ctrl.fine_requested

    last = sim.frame(Pose(0.0, 0.0))  # 133 ms elapsed >= 120 ms
    assert ctrl.fine_active
    assert ctrl.fine_requested
    assert ctrl.fine_status == "Fine: on"
    assert last.fine is True
    assert cursor.position() == pytest.approx(anchor_cursor, abs=0.5)

    # While held, head motion is scaled by fine_mode.gain (0.25).
    sim.hold(0.1, 0.0, 1.5)
    expected_x = anchor_cursor[0] + (YAW_0_1_X - CENTER[0]) * 0.25
    assert cursor.position()[0] == pytest.approx(expected_x, abs=1.0)
    assert cursor.position()[0] < YAW_0_1_X - 50


def test_cornix_short_tap_does_not_trigger_fine_mode(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)

    monitor.pressed = True
    for _ in range(4):  # 100 ms < 120 ms
        sim.frame(Pose(0.0, 0.0))
    monitor.pressed = False
    last = sim.frame(Pose(0.0, 0.0))
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    assert ctrl.fine_status == "Fine: off"
    assert last.fine is False
    assert cursor.position() == pytest.approx(CENTER, abs=1.0)

    # A second press that stays held does trigger it.
    _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active


def test_cornix_release_returns_to_absolute_mapping_immediately(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active
    sim.hold(0.1, 0.0, 1.5)
    assert cursor.position()[0] < YAW_0_1_X - 50

    monitor.pressed = False
    released = sim.frame(Pose(0.1, 0.0))
    assert released.fine is False
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    assert ctrl.fine_status == "Fine: off"
    assert released.target == pytest.approx((YAW_0_1_X, CENTER[1]), abs=1.0)
    assert cursor.position() == pytest.approx((YAW_0_1_X, CENTER[1]), abs=1.0)


def test_hotkey_and_cornix_fine_mode_are_ored(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)

    # Cornix starts fine mode; pressing the hotkey adds a second source.
    _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active
    ctrl.request_fine_mode_on()
    sim.frame(Pose(0.0, 0.0))
    assert ctrl.fine_active

    # Releasing Cornix while the hotkey is held keeps fine mode on.
    monitor.pressed = False
    sim.frame(Pose(0.0, 0.0))
    assert ctrl.fine_active
    assert ctrl.fine_requested

    # Releasing the hotkey now leaves no source -> immediate absolute return.
    ctrl.request_fine_mode_off()
    released = sim.frame(Pose(0.0, 0.0))
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    assert released.fine is False
    assert released.target == pytest.approx(CENTER, abs=1.0)

    # Reverse order: hotkey first, then Cornix, hotkey off keeps fine mode.
    ctrl.request_fine_mode_on()
    sim.frame(Pose(0.0, 0.0))
    assert ctrl.fine_active
    _hold_cornix(ctrl, sim, monitor, frames=5)
    ctrl.request_fine_mode_off()
    sim.frame(Pose(0.0, 0.0))
    assert ctrl.fine_active
    assert ctrl.fine_requested
    monitor.pressed = False
    released = sim.frame(Pose(0.0, 0.0))
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    assert released.target == pytest.approx(CENTER, abs=1.0)


def test_cornix_fine_mode_clears_on_pause_and_resumes_without_a_jump(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    _hold_cornix(ctrl, sim, monitor, frames=5)
    sim.hold(0.1, 0.0, 1.0)
    assert ctrl.fine_active

    ctrl.request_pause()
    sim.frame(Pose(0.1, 0.0))
    assert ctrl.state == State.PAUSED
    assert not ctrl.fine_active
    assert not ctrl.fine_requested

    # Still holding the key while paused must not keep any fine state.
    for _ in range(6):
        sim.frame(Pose(0.1, 0.0))
    assert not ctrl.fine_active
    assert not ctrl.fine_requested

    # Resume with the key still physically held: hold timer starts over, and when it
    # activates the anchor is fresh so the cursor does not jump.
    ctrl.request_resume()
    first = sim.frame(Pose(0.1, 0.0))
    assert ctrl.state == State.RUNNING
    assert first.fine is False
    assert not ctrl.fine_active
    settled = cursor.position()
    for _ in range(4):
        sim.frame(Pose(0.1, 0.0))
    assert ctrl.fine_active
    assert cursor.position() == pytest.approx(settled, abs=1.0)


@pytest.mark.parametrize(
    "request_name,expected_state",
    [
        ("request_simple_calibrate", State.SIMPLE_CALIBRATING),
        ("request_recenter", State.RECENTERING),
        ("request_recalibrate", State.CALIBRATING),
    ],
)
def test_cornix_fine_mode_clears_during_calibration(make, request_name, expected_state):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active

    getattr(ctrl, request_name)()
    sim.frame(Pose(0.0, 0.0))
    assert ctrl.state == expected_state
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    for _ in range(5):
        sim.frame(Pose(0.0, 0.0))
        if ctrl.state != expected_state:
            break
        assert not ctrl.fine_active
        assert not ctrl.fine_requested


def test_cornix_fine_mode_clears_on_face_loss_and_returns_without_jump(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    _hold_cornix(ctrl, sim, monitor, frames=5)
    sim.hold(0.1, 0.0, 1.0)
    assert ctrl.fine_active
    held_pos = cursor.position()

    # Short dropout clears fine state and leaves no request behind.
    sim.frame(None)
    assert ctrl.state == State.RUNNING
    assert not ctrl.fine_active
    assert not ctrl.fine_requested

    # Re-enter fine mode, then lose the face long enough for FACE_LOST. Keep holding
    # the Cornix key the whole time.
    sim.hold(0.1, 0.0, 1.5)
    if not ctrl.fine_active:
        _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active
    sim.no_face(FACE_LOST_TIMEOUT + 0.2)
    assert ctrl.state == State.FACE_LOST
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    held_pos = cursor.position()

    # Face returns pointing somewhere else while the key is still held. The first frame
    # must not jump, and after hold_ms fine mode re-anchors at the current position.
    first = sim.frame(Pose(0.25, 0.0))
    assert ctrl.state == State.RUNNING
    assert first.fine is False
    assert first.target == pytest.approx(held_pos, abs=1.0)
    assert not ctrl.fine_active
    for _ in range(5):
        sim.frame(Pose(0.25, 0.0))
    assert ctrl.fine_active
    assert cursor.position() == pytest.approx(held_pos, abs=1.0)


def test_reload_configures_cornix_and_clears_fine_when_disabled(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.5)
    _hold_cornix(ctrl, sim, monitor, frames=5)
    assert ctrl.fine_active

    disabled = replace(
        ctrl.config,
        cornix=replace(ctrl.config.cornix, enabled=False),
    )
    ctrl.request_reload(disabled, has_saved_calibration=True)
    sim.frame(Pose(0.0, 0.0))
    assert monitor.configured[-1].enabled is False
    assert not ctrl.fine_active
    assert not ctrl.fine_requested
    assert ctrl.cornix_status == "Cornix: off"

    # Reloading with new cells/hold_ms updates the monitor and re-enables it.
    enabled = replace(
        ctrl.config,
        cornix=CornixConfig(
            enabled=True,
            poll_ms=20,
            hold_ms=60,
            fine_keys=(CornixCell(6, 0), CornixCell(7, 5)),
        ),
    )
    ctrl.request_reload(enabled, has_saved_calibration=True)
    sim.frame(Pose(0.0, 0.0))
    assert monitor.configured[-1].poll_ms == 20
    assert monitor.configured[-1].hold_ms == 60
    assert monitor.configured[-1].fine_keys == (CornixCell(6, 0), CornixCell(7, 5))
    for _ in range(3):  # 2 * DT = 66.7 ms >= 60 ms
        sim.frame(Pose(0.0, 0.0))
    assert ctrl.fine_active


def test_menu_shows_cornix_fine_status_and_warning(tmp_path, make):
    from headmouse.app import HeadMouseApp

    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.3)

    class Loop:
        stopped = False

    app = HeadMouseApp(ctrl, Loop(), tmp_path / "config.json", lambda: (Config(), True))
    app._first_tick = False
    app._tick(None)
    assert app._fine_status_item.title == "Fine: off"
    assert app._cornix_status_item.title == "Cornix: on"

    _hold_cornix(ctrl, sim, monitor, frames=5)
    app._tick(None)
    assert ctrl.fine_active
    assert app._fine_status_item.title == "Fine: on"
    assert "Fine: on" in app._status_item.title

    monitor.pressed = False
    sim.frame(Pose(0.0, 0.0))
    app._tick(None)
    assert app._fine_status_item.title == "Fine: off"

    monitor._label = "⚠️ Cornix: on (not connected)"
    app._tick(None)
    assert app._cornix_status_item.title == "⚠️ Cornix: on (not connected)"


def test_controller_stop_closes_cornix_monitor(make):
    monitor = FakeCornixMonitor()
    ctrl, cursor, sim = make(
        _fast_config(), has_saved=True, cornix_monitor=monitor
    )
    sim.hold(0.0, 0.0, 0.3)
    ctrl.stop()
    assert monitor.closed
    assert not monitor.running
    ctrl.process(Pose(0.0, 0.0), sim.t + 0.1)
    assert not monitor.running


# --- config, overrides, save helper -----------------------------------------


def test_cornix_config_defaults_and_round_trip(tmp_path):
    cfg = config_from_dict({})
    assert cfg.cornix.enabled is True
    assert cfg.cornix.poll_ms == 50
    assert cfg.cornix.hold_ms == 120
    assert cfg.cornix.fine_keys == (CornixCell(7, 5),)

    custom = config_from_dict(
        {
            "cornix": {
                "enabled": False,
                "poll_ms": 25,
                "hold_ms": 80,
                "fine_keys": [{"row": 7, "col": 5}, {"row": 2, "col": 1}],
            }
        }
    )
    assert custom.cornix.enabled is False
    assert custom.cornix.poll_ms == 25
    assert custom.cornix.hold_ms == 80
    assert custom.cornix.fine_keys == (CornixCell(7, 5), CornixCell(2, 1))

    path = tmp_path / "config.json"
    write_config(custom, path)
    assert load_config(path).cornix == custom.cornix


@pytest.mark.parametrize(
    "bad",
    [
        {"cornix": []},
        {"cornix": "on"},
        {"cornix": {"enabled": "yes"}},
        {"cornix": {"enabled": 1}},
        {"cornix": {"poll_ms": 0}},
        {"cornix": {"poll_ms": -10}},
        {"cornix": {"poll_ms": "fast"}},
        {"cornix": {"poll_ms": True}},
        {"cornix": {"hold_ms": 0}},
        {"cornix": {"hold_ms": -120}},
        {"cornix": {"hold_ms": "long"}},
        {"cornix": {"hold_ms": True}},
        {"cornix": {"fine_keys": {"row": 7, "col": 5}}},
        {"cornix": {"fine_keys": []}},
        {"cornix": {"fine_keys": ["row 7 col 5"]}},
        {"cornix": {"fine_keys": [{"row": -1, "col": 5}]}},
        {"cornix": {"fine_keys": [{"row": 7, "col": -1}]}},
        {"cornix": {"fine_keys": [{"row": 30, "col": 5}]}},
        {"cornix": {"fine_keys": [{"row": 7, "col": 8}]}},
        {"cornix": {"fine_keys": [{"row": 1.5, "col": 5}]}},
        {"cornix": {"fine_keys": [{"row": True, "col": 5}]}},
        {"cornix": {"fine_keys": [{"row": 7}]}},
        {"cornix": {"fine_keys": [{"row": 7, "col": "5"}]}},
    ],
)
def test_cornix_config_rejects_bad_values(bad):
    with pytest.raises(ConfigError):
        config_from_dict(bad)


def test_no_cornix_override_and_cli_flag():
    from headmouse.cli import build_parser, overrides_from_args

    assert build_parser().parse_args([]).no_cornix is False
    args = build_parser().parse_args(["--no-cornix"])
    assert args.no_cornix is True
    overrides = overrides_from_args(args)
    assert overrides.cornix_enabled is False
    base = Config(cornix=CornixConfig(poll_ms=25, fine_keys=(CornixCell(1, 2),)))
    out = overrides.apply(base)
    assert out.cornix.enabled is False
    assert out.cornix.poll_ms == 25
    assert out.cornix.fine_keys == (CornixCell(1, 2),)
    assert Overrides().apply(base) == base


def test_save_cornix_fine_keys_preserves_other_config_and_unknown_keys(tmp_path):
    path = tmp_path / "config.json"
    path.write_text(
        '{"gain_x": 2.0, "note": "mine", "cornix": {"poll_ms": 30, "hold_ms": 90}}'
    )
    save_cornix_fine_keys((CornixCell(7, 5),), path)
    data = __import__("json").loads(path.read_text())
    assert data["gain_x"] == 2.0 and data["note"] == "mine"
    assert data["cornix"]["poll_ms"] == 30 and data["cornix"]["hold_ms"] == 90
    assert data["cornix"]["fine_keys"] == [{"row": 7, "col": 5}]
    assert load_config(path).cornix.fine_keys == (CornixCell(7, 5),)

    save_cornix_fine_keys((CornixCell(1, 0),), path, append=True)
    assert load_config(path).cornix.fine_keys == (CornixCell(7, 5), CornixCell(1, 0))


def test_save_cornix_fine_keys_creates_new_file_without_calibration(tmp_path):
    path = tmp_path / "new" / "config.json"
    save_cornix_fine_keys((CornixCell(7, 5),), path)
    from headmouse.config import has_saved_calibration

    assert not has_saved_calibration(path)
    assert load_config(path).cornix.fine_keys == (CornixCell(7, 5),)
    with pytest.raises(ConfigError):
        save_cornix_fine_keys((), tmp_path / "empty.json")
