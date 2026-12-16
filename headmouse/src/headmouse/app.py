"""Menu bar app (rumps). Runs on the main thread; tracking runs in a worker thread."""

from __future__ import annotations

import logging
import signal
import subprocess
from collections.abc import Callable
from pathlib import Path
from typing import Any

import rumps

from .config import Config, ConfigError
from .controller import Controller, State
from .cornix import format_unlock_combo
from .cursor import accessibility_trusted
from .hotkey import GlobalHotkey
from .runner import TrackingLoop

log = logging.getLogger(__name__)

_TITLES = {
    State.CALIBRATING: "HM 🎯",
    State.SIMPLE_CALIBRATING: "HM 🎯",
    State.RECENTERING: "HM 🎯",
    State.RUNNING: "HM ●",
    State.PAUSED: "HM ⏸",
    State.DARK_PAUSED: "HM ⏸",
    State.INPUT_GUARDED: "HM ⏸",
    State.FACE_LOST: "HM ◌",
}


def _with_hotkey(title: str, hotkey_label: str) -> str:
    return f"{title} ({hotkey_label})" if hotkey_label else title


class _CornixLockPrompt:
    """Small floating, non-activating panel asking the user to unlock the Cornix LP."""

    FADE_SECONDS = 0.3
    WIDTH = 440.0
    HEIGHT = 128.0
    TITLE = "Cornix のロックを解除してください"

    def __init__(self) -> None:
        self._panel: Any | None = None
        self._title_label: Any | None = None
        self._hint_label: Any | None = None
        self._visible = False
        self._hint_text: str | None = None
        self._generation = 0

    def _ensure_panel(self) -> None:
        if self._panel is not None:
            return
        import AppKit
        import Quartz

        screen = AppKit.NSScreen.mainScreen()
        if screen is None:
            return
        frame = screen.frame()
        width, height = self.WIDTH, self.HEIGHT
        x = frame.origin.x + (frame.size.width - width) / 2.0
        y = frame.origin.y + (frame.size.height - height) / 2.0 + 40.0
        style = (
            getattr(AppKit, "NSWindowStyleMaskBorderless", 1 << 0)
            | getattr(AppKit, "NSWindowStyleMaskNonactivatingPanel", 1 << 7)
        )
        panel = AppKit.NSPanel.alloc().initWithContentRect_styleMask_backing_defer_(
            AppKit.NSMakeRect(x, y, width, height),
            style,
            getattr(AppKit, "NSBackingStoreBuffered", 2),
            False,
        )
        panel.setLevel_(getattr(AppKit, "NSFloatingWindowLevel", 3))
        panel.setOpaque_(False)
        panel.setBackgroundColor_(AppKit.NSColor.clearColor())
        panel.setHasShadow_(True)
        panel.setIgnoresMouseEvents_(True)
        panel.setHidesOnDeactivate_(False)
        panel.setBecomesKeyOnlyIfNeeded_(True)
        panel.setReleasedWhenClosed_(False)
        behavior = (
            getattr(AppKit, "NSWindowCollectionBehaviorCanJoinAllSpaces", 1 << 0)
            | getattr(AppKit, "NSWindowCollectionBehaviorStationary", 1 << 4)
            | getattr(AppKit, "NSWindowCollectionBehaviorFullScreenAuxiliary", 1 << 8)
        )
        panel.setCollectionBehavior_(behavior)
        panel.setAlphaValue_(0.0)

        view = AppKit.NSView.alloc().initWithFrame_(AppKit.NSMakeRect(0, 0, width, height))
        view.setWantsLayer_(True)
        layer = view.layer()
        if layer is not None:
            layer.setCornerRadius_(18.0)
            layer.setMasksToBounds_(True)
            layer.setBackgroundColor_(
                Quartz.CGColorCreateGenericRGB(
                    0.08,
                    0.08,
                    0.10,
                    0.90,
                )
            )

        title = AppKit.NSTextField.alloc().initWithFrame_(
            AppKit.NSMakeRect(20.0, 68.0, width - 40.0, 30.0)
        )
        title.setStringValue_(self.TITLE)
        title.setBezeled_(False)
        title.setDrawsBackground_(False)
        title.setEditable_(False)
        title.setSelectable_(False)
        title.setAlignment_(getattr(AppKit, "NSTextAlignmentCenter", 1))
        title.setFont_(AppKit.NSFont.boldSystemFontOfSize_(18.0))
        title.setTextColor_(AppKit.NSColor.whiteColor())

        hint = AppKit.NSTextField.alloc().initWithFrame_(
            AppKit.NSMakeRect(20.0, 32.0, width - 40.0, 24.0)
        )
        hint.setStringValue_("A と S を同時に押し続けてください")
        hint.setBezeled_(False)
        hint.setDrawsBackground_(False)
        hint.setEditable_(False)
        hint.setSelectable_(False)
        hint.setAlignment_(getattr(AppKit, "NSTextAlignmentCenter", 1))
        hint.setFont_(AppKit.NSFont.systemFontOfSize_(13.5))
        hint.setTextColor_(AppKit.NSColor.colorWithCalibratedWhite_alpha_(0.86, 1.0))

        view.addSubview_(title)
        view.addSubview_(hint)
        panel.setContentView_(view)
        self._panel = panel
        self._title_label = title
        self._hint_label = hint

    def _animate_alpha(self, alpha: float) -> None:
        if self._panel is None:
            return
        import AppKit

        AppKit.NSAnimationContext.beginGrouping()
        context = AppKit.NSAnimationContext.currentContext()
        context.setDuration_(self.FADE_SECONDS)
        self._panel.animator().setAlphaValue_(alpha)
        AppKit.NSAnimationContext.endGrouping()

    def show(self, combo: tuple[Any, ...]) -> None:
        self._ensure_panel()
        if self._panel is None:
            return
        hint = f"{format_unlock_combo(combo, joiner=' と ')} を同時に押し続けてください"
        if self._title_label is not None:
            self._title_label.setStringValue_(self.TITLE)
        if self._hint_label is not None and hint != self._hint_text:
            self._hint_label.setStringValue_(hint)
            self._hint_text = hint
        if self._visible:
            return
        self._visible = True
        self._generation += 1
        self._panel.setAlphaValue_(0.0)
        self._panel.orderFrontRegardless()
        self._animate_alpha(1.0)

    def hide(self, *, immediate: bool = False) -> None:
        if self._panel is None:
            return
        if immediate:
            self._visible = False
            self._generation += 1
            self._panel.setAlphaValue_(0.0)
            self._panel.orderOut_(None)
            return
        if not self._visible:
            return
        self._visible = False
        self._generation += 1
        generation = self._generation
        self._animate_alpha(0.0)
        try:
            from PyObjCTools import AppHelper

            AppHelper.callLater(self.FADE_SECONDS + 0.05, self._finish_hide, generation)
        except Exception:
            log.debug("could not schedule lock prompt fade-out", exc_info=True)
            self._finish_hide(generation)

    def _finish_hide(self, generation: int) -> None:
        if generation != self._generation or self._visible or self._panel is None:
            return
        self._panel.setAlphaValue_(0.0)
        self._panel.orderOut_(None)

    def close(self) -> None:
        self.hide(immediate=True)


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
        self._lock_prompt: _CornixLockPrompt | None = None
        self._hotkey = GlobalHotkey(
            self._on_hotkey,
            self._on_recenter_hotkey,
            self._on_simple_calibrate_hotkey,
            self._on_magnet_toggle_hotkey,
            on_fine_mode=self._on_fine_mode_hotkey,
            bindings=controller.config.hotkeys.bindings(),
        )

        hk = controller.config.hotkeys
        self._status_item = rumps.MenuItem("Starting…")
        self._cal_status_item = rumps.MenuItem(self._controller.calibration_status)
        self._magnet_status_item = rumps.MenuItem(self._controller.magnet_status)
        self._cornix_status_item = rumps.MenuItem(self._controller.cornix_status)
        self._fine_status_item = rumps.MenuItem(self._controller.fine_status)
        self._light_status_item = rumps.MenuItem(self._controller.light_status)
        self._guard_status_item = rumps.MenuItem(self._controller.input_guard_status)
        self._hotkey_warn_item = rumps.MenuItem("")
        self._pause_item = rumps.MenuItem(
            _with_hotkey("Pause", hk.pause), callback=self._on_pause
        )
        self._magnet_item = rumps.MenuItem(
            _with_hotkey("Magnet snap", hk.magnet_toggle), callback=self._on_toggle_magnet
        )
        self._simple_cal_item = rumps.MenuItem(
            _with_hotkey("Simple calibration (center only)", hk.simple_calibrate),
            callback=self._on_simple_calibrate,
        )
        self._recenter_item = rumps.MenuItem(
            _with_hotkey("Recenter — look at center", hk.recenter),
            callback=self._on_recenter,
        )
        self.menu = [
            self._status_item,
            self._cal_status_item,
            self._magnet_status_item,
            self._cornix_status_item,
            self._fine_status_item,
            self._light_status_item,
            self._guard_status_item,
            self._hotkey_warn_item,
            None,
            self._pause_item,
            self._magnet_item,
            self._simple_cal_item,
            self._recenter_item,
            rumps.MenuItem("Full calibration", callback=self._on_recalibrate),
            rumps.MenuItem("Reload config", callback=self._on_reload),
            rumps.MenuItem("Open config", callback=self._on_open_config),
            None,
            rumps.MenuItem("Quit", callback=self._on_quit),
        ]
        self._sync_hotkey_labels()
        self._timer = rumps.Timer(self._tick, 0.25)
        self._first_tick = True

    def _sync_hotkey_labels(self) -> None:
        hk = self._controller.config.hotkeys
        verb = "Resume" if self._controller.state == State.PAUSED else "Pause"
        self._pause_item.title = _with_hotkey(verb, hk.pause)
        self._magnet_item.title = _with_hotkey("Magnet snap", hk.magnet_toggle)
        self._magnet_item.state = 1 if self._controller.magnet_enabled else 0
        self._simple_cal_item.title = _with_hotkey(
            "Simple calibration (center only)", hk.simple_calibrate
        )
        self._recenter_item.title = _with_hotkey("Recenter — look at center", hk.recenter)
        if hk.warnings:
            self._hotkey_warn_item.title = f"⚠️ {hk.warnings[0]}"
            if hasattr(self._hotkey_warn_item, "_menuitem"):
                self._hotkey_warn_item._menuitem.setHidden_(False)
        else:
            self._hotkey_warn_item.title = ""
            if hasattr(self._hotkey_warn_item, "_menuitem"):
                self._hotkey_warn_item._menuitem.setHidden_(True)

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
        # Install the global pointer monitor on the main thread before the event loop runs.
        self._controller.start_input_guard()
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
                log.warning("global hotkey unavailable; use the menu bar or 'headmouse trigger'")
            if accessibility_trusted() is False:
                hk = self._controller.config.hotkeys
                active = " / ".join(
                    label
                    for label in (
                        hk.pause,
                        hk.recenter,
                        hk.simple_calibrate,
                        hk.magnet_toggle,
                        hk.fine_mode,
                    )
                    if label
                )
                log.warning(
                    "Accessibility permission is missing for this app/terminal. Cursor movement, "
                    "AX magnet snap, and global hotkeys (%s) may not work; see the README.",
                    active or "none",
                )
        if self._loop.stopped:
            self._close_cornix_lock_prompt()
            return
        state = self._controller.state
        self._cal_status_item.title = self._controller.calibration_status
        self._magnet_status_item.title = self._controller.magnet_status
        self._cornix_status_item.title = self._controller.cornix_status
        self._fine_status_item.title = self._controller.fine_status
        self._light_status_item.title = self._controller.light_status
        self._guard_status_item.title = self._controller.input_guard_status
        self._sync_hotkey_labels()
        if self._fatal:
            self._close_cornix_lock_prompt()
            self.title = "HM ⚠️"
            self._status_item.title = f"Stopped: {self._fatal.splitlines()[0]}"
            return
        self._sync_cornix_lock_prompt()
        self.title = "HM ⚠️" if self._notice else _TITLES[state]
        status_text = self._notice or self._controller.status
        if self._controller.fine_active:
            status_text = f"{status_text} ({self._controller.fine_status})"
        self._status_item.title = status_text

    def _sync_cornix_lock_prompt(self) -> None:
        if self._controller.cornix_locked:
            if self._lock_prompt is None:
                self._lock_prompt = _CornixLockPrompt()
            try:
                self._lock_prompt.show(self._controller.cornix_unlock_combo)
            except Exception:
                log.debug("could not show Cornix lock prompt", exc_info=True)
        elif self._lock_prompt is not None:
            try:
                self._lock_prompt.hide()
            except Exception:
                log.debug("could not hide Cornix lock prompt", exc_info=True)

    def _close_cornix_lock_prompt(self) -> None:
        prompt = self._lock_prompt
        if prompt is None:
            return
        try:
            prompt.close()
        except Exception:
            log.debug("could not close Cornix lock prompt", exc_info=True)

    def _on_hotkey(self) -> None:
        self._controller.request_toggle_pause()

    def _on_recenter_hotkey(self) -> None:
        self._controller.request_recenter()

    def _on_simple_calibrate_hotkey(self) -> None:
        self._controller.request_simple_calibrate()

    def _on_magnet_toggle_hotkey(self) -> None:
        self._controller.request_toggle_magnet()

    def _on_fine_mode_hotkey(self, active: bool) -> None:
        self._controller.request_set_fine_mode(active)

    def _on_pause(self, _item: rumps.MenuItem) -> None:
        self._controller.request_toggle_pause()

    def _on_toggle_magnet(self, _item: rumps.MenuItem) -> None:
        self._controller.request_toggle_magnet()

    def _on_simple_calibrate(self, _item: rumps.MenuItem) -> None:
        self._controller.request_simple_calibrate()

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
            config = loaded
            self._controller.request_reload(config)
        self._hotkey.set_bindings(config.hotkeys.bindings())

    def _on_open_config(self, _item: rumps.MenuItem) -> None:
        subprocess.Popen(["open", "-t", str(self._config_path)])

    def _on_quit(self, _item: rumps.MenuItem) -> None:
        self._quit()

    def _quit(self) -> None:
        # Stop touching the cursor first, then tear down.
        self._close_cornix_lock_prompt()
        self._controller.stop()
        self._hotkey.uninstall()
        self._loop.stop()
        rumps.quit_application()
