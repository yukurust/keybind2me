"""Menu bar app (rumps). Runs on the main thread; tracking runs in a worker thread."""

from __future__ import annotations

import logging
import signal
import subprocess
from collections.abc import Callable
from pathlib import Path

import rumps

from .config import Config, ConfigError
from .controller import Controller, State
from .cursor import accessibility_trusted
from .hotkey import HOTKEY_LABEL, RECENTER_HOTKEY_LABEL, GlobalHotkey
from .runner import TrackingLoop

log = logging.getLogger(__name__)

_TITLES = {
    State.CALIBRATING: "HM 🎯",
    State.RECENTERING: "HM 🎯",
    State.RUNNING: "HM ●",
    State.PAUSED: "HM ⏸",
    State.FACE_LOST: "HM ◌",
}


class HeadMouseApp(rumps.App):
    def __init__(
        self,
        controller: Controller,
        loop: TrackingLoop,
        config_path: Path,
        reload_config: Callable[[], Config | tuple[Config, bool]],
    ):
        super().__init__("HM", quit_button=None)
        self._controller = controller
        self._loop = loop
        self._config_path = config_path
        self._reload_config = reload_config
        self._fatal: str | None = None
        self._notice: str | None = None  # transient problem to show in the status line
        self._hotkey = GlobalHotkey(self._on_hotkey, self._on_recenter_hotkey)

        self._status_item = rumps.MenuItem("Starting…")
        self._cal_status_item = rumps.MenuItem(self._controller.calibration_status)
        self._pause_item = rumps.MenuItem(f"Pause ({HOTKEY_LABEL})", callback=self._on_pause)
        self.menu = [
            self._status_item,
            self._cal_status_item,
            None,
            self._pause_item,
            rumps.MenuItem(
                f"Recenter — look at center ({RECENTER_HOTKEY_LABEL})",
                callback=self._on_recenter,
            ),
            rumps.MenuItem("Full calibration", callback=self._on_recalibrate),
            rumps.MenuItem("Reload config", callback=self._on_reload),
            rumps.MenuItem("Open config", callback=self._on_open_config),
            None,
            rumps.MenuItem("Quit", callback=self._on_quit),
        ]
        self._timer = rumps.Timer(self._tick, 0.25)
        self._first_tick = True

    # ------------------------------------------------------------------ events from worker
    def on_loop_event(self, kind: str, **info: object) -> None:
        """Called from the worker thread: only stash data, the timer renders it."""
        if kind == "fatal":
            self._fatal = str(info.get("message"))
        elif kind == "camera_error":
            self._notice = str(info.get("message"))
        elif kind == "camera_ok":
            self._notice = None

    # ------------------------------------------------------------------ main thread
    def run(self, **options) -> None:  # type: ignore[override]
        # No Dock icon / app switcher entry for the python process.
        try:
            import AppKit

            AppKit.NSApplication.sharedApplication().setActivationPolicy_(
                AppKit.NSApplicationActivationPolicyAccessory
            )
        except Exception:
            log.debug("could not set accessory activation policy", exc_info=True)
        signal.signal(signal.SIGTERM, lambda *_: self._quit())
        self._timer.start()
        super().run(**options)

    def _tick(self, _timer: rumps.Timer) -> None:
        if self._first_tick:
            self._first_tick = False
            # rumps installs its own SIGINT handler (a Mach port) right before the event loop
            # starts, which would end the process without our teardown. Take it over here.
            try:
                from PyObjCTools import MachSignals

                MachSignals.signal(signal.SIGINT, lambda _signum: self._quit())
            except Exception:
                log.debug("could not install the SIGINT handler", exc_info=True)
            if not self._hotkey.install():
                log.warning("global hotkey unavailable; use the menu bar to pause")
            if accessibility_trusted() is False:
                log.warning(
                    "Accessibility permission is missing for this app/terminal. Cursor movement "
                    "and the %s / %s hotkeys may not work; see the README.",
                    HOTKEY_LABEL,
                    RECENTER_HOTKEY_LABEL,
                )
        if self._loop.stopped:
            return
        state = self._controller.state
        self._cal_status_item.title = self._controller.calibration_status
        if self._fatal:
            self.title = "HM ⚠️"
            self._status_item.title = f"Stopped: {self._fatal.splitlines()[0]}"
            return
        self.title = "HM ⚠️" if self._notice else _TITLES[state]
        self._status_item.title = self._notice or self._controller.status
        verb = "Resume" if state == State.PAUSED else "Pause"
        self._pause_item.title = f"{verb} ({HOTKEY_LABEL})"

    def _on_hotkey(self) -> None:
        self._controller.request_toggle_pause()

    def _on_recenter_hotkey(self) -> None:
        self._controller.request_recenter()

    def _on_pause(self, _item: rumps.MenuItem) -> None:
        self._controller.request_toggle_pause()

    def _on_recenter(self, _item: rumps.MenuItem) -> None:
        self._controller.request_recenter()

    def _on_recalibrate(self, _item: rumps.MenuItem) -> None:
        self._controller.request_recalibrate()

    def _on_reload(self, _item: rumps.MenuItem) -> None:
        try:
            loaded = self._reload_config()
        except ConfigError as e:
            log.error("reload failed: %s", e)
            rumps.alert("headmouse: config not reloaded", str(e))
            return
        if isinstance(loaded, tuple):
            config, has_saved = loaded
            self._controller.request_reload(config, has_saved_calibration=has_saved)
        else:
            self._controller.request_reload(loaded)

    def _on_open_config(self, _item: rumps.MenuItem) -> None:
        subprocess.Popen(["open", "-t", str(self._config_path)])

    def _on_quit(self, _item: rumps.MenuItem) -> None:
        self._quit()

    def _quit(self) -> None:
        # Stop touching the cursor first, then tear down.
        self._controller.stop()
        self._hotkey.uninstall()
        self._loop.stop()
        rumps.quit_application()
