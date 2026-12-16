"""Local Unix domain socket IPC so ``headmouse trigger <action>`` can drive a running instance."""

from __future__ import annotations

import logging
import os
import socket
import threading
from pathlib import Path

from .controller import Controller
from .tracker import CACHE_DIR

log = logging.getLogger(__name__)

CONTROL_SOCKET_PATH = CACHE_DIR / "control.sock"
TRIGGER_ACTIONS = (
    "simple-calibrate",
    "recenter",
    "calibrate",
    "pause",
    "resume",
    "toggle-pause",
    "toggle-magnet",
    "magnet-on",
    "magnet-off",
    "fine-on",
    "fine-off",
    "toggle-fine",
    "status",
)


class ControlError(RuntimeError):
    """Could not reach a running headmouse process or it rejected the command."""


def dispatch_command(controller: Controller, raw_command: str) -> str:
    """Execute one control command on ``controller`` and return a single-line status string."""
    cmd = raw_command.strip().lower().replace("_", "-")
    if cmd == "simple-calibrate":
        controller.request_simple_calibrate()
        return "ok: simple calibration started"
    if cmd == "recenter":
        controller.request_recenter()
        return "ok: recenter started"
    if cmd in ("calibrate", "full-calibrate"):
        controller.request_recalibrate()
        return "ok: full calibration started"
    if cmd == "pause":
        controller.request_pause()
        return "ok: paused"
    if cmd == "resume":
        controller.request_resume()
        return "ok: resumed"
    if cmd == "toggle-pause":
        controller.request_toggle_pause()
        return "ok: toggled pause"
    if cmd == "toggle-magnet":
        controller.request_toggle_magnet()
        return "ok: toggled magnet snap"
    if cmd == "magnet-on":
        controller.request_set_magnet(True)
        return "ok: magnet snap enabled"
    if cmd == "magnet-off":
        controller.request_set_magnet(False)
        return "ok: magnet snap disabled"
    if cmd == "fine-on":
        controller.request_set_fine_mode(True)
        return "ok: fine mode enabled"
    if cmd == "fine-off":
        controller.request_set_fine_mode(False)
        return "ok: fine mode disabled"
    if cmd == "toggle-fine":
        controller.request_toggle_fine_mode()
        return "ok: toggled fine mode"
    if cmd == "status":
        dark = "on" if controller.dark_paused else "off"
        return (
            f"ok: {controller.state.value} | {controller.calibration_status} | "
            f"{controller.magnet_status} | {controller.fine_status} | "
            f"{controller.light_status} | {controller.input_guard_status} | "
            f"dark pause: {dark}"
        )
    return f"error: unknown command {raw_command.strip()!r}"


def _probe_live_socket(path: Path, timeout: float = 0.2) -> bool:
    if not path.exists():
        return False
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(timeout)
            client.connect(str(path))
            client.sendall(b"status\n")
            reply = client.recv(256)
            return reply.startswith(b"ok:")
    except OSError:
        return False


class ControlServer:
    """Tiny single-user Unix domain socket server bound to ``path`` (mode 0600)."""

    def __init__(self, controller: Controller, path: Path = CONTROL_SOCKET_PATH):
        self._controller = controller
        self.path = Path(path)
        self._sock: socket.socket | None = None
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._owns_socket = False

    def start(self) -> bool:
        if _probe_live_socket(self.path):
            log.warning(
                "control socket %s is already served by another headmouse instance", self.path
            )
            return False
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            if self.path.exists():
                self.path.unlink()
            srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            srv.bind(str(self.path))
            os.chmod(self.path, 0o600)
            srv.listen(4)
            srv.settimeout(0.25)
        except OSError as e:
            log.warning("could not open control socket %s: %s", self.path, e)
            return False

        self._sock = srv
        self._owns_socket = True
        self._stop.clear()
        self._thread = threading.Thread(target=self._serve, name="headmouse-ipc", daemon=True)
        self._thread.start()
        return True

    def _serve(self) -> None:
        assert self._sock is not None
        while not self._stop.is_set():
            try:
                conn, _ = self._sock.accept()
            except TimeoutError:
                continue
            except OSError:
                break
            try:
                with conn:
                    conn.settimeout(1.0)
                    data = conn.recv(256).decode("utf-8", errors="replace")
                    line = data.splitlines()[0] if data else ""
                    reply = dispatch_command(self._controller, line)
                    conn.sendall((reply + "\n").encode("utf-8"))
            except OSError:
                log.debug("control socket client disconnected early", exc_info=True)

    def stop(self) -> None:
        self._stop.set()
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None
        if self._thread is not None and self._thread is not threading.current_thread():
            self._thread.join(timeout=1.0)
        if self._owns_socket:
            try:
                self.path.unlink(missing_ok=True)
            except OSError:
                pass
            self._owns_socket = False


def send_trigger(
    command: str, path: Path = CONTROL_SOCKET_PATH, *, timeout: float = 2.0
) -> str:
    """Send ``command`` to a running headmouse process and return its response line."""
    path = Path(path)
    if not path.exists():
        raise ControlError(f"headmouse does not appear to be running (no socket at {path})")
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(timeout)
            client.connect(str(path))
            client.sendall((command.strip() + "\n").encode("utf-8"))
            data = client.recv(512).decode("utf-8", errors="replace").strip()
    except OSError as e:
        raise ControlError(f"cannot connect to headmouse at {path}: {e}") from e
    if data.startswith("error:"):
        raise ControlError(data)
    return data
