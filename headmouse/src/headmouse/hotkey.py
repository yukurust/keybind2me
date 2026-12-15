"""Global hotkeys (Ctrl+Option+Cmd+H to pause, Ctrl+Option+Cmd+R to recenter) via NSEvent.

Matching is by physical key code, not by character: with Option held, "h" produces "˙" and "r"
produces "®" on macOS, which breaks character-based matching. Needs Input Monitoring /
Accessibility permission; without it nothing fires, which is why the menu bar items always work too.
"""

from __future__ import annotations

import logging
from collections.abc import Callable

log = logging.getLogger(__name__)

HOTKEY_LABEL = "⌃⌥⌘H"
PAUSE_HOTKEY_LABEL = HOTKEY_LABEL
HOTKEY_KEYCODE = 4  # kVK_ANSI_H (physical key; same position on ANSI/JIS)

RECENTER_HOTKEY_LABEL = "⌃⌥⌘R"
RECENTER_HOTKEY_KEYCODE = 15  # kVK_ANSI_R (physical key; same position on ANSI/JIS)

# NSEventModifierFlag bits
FLAG_SHIFT = 1 << 17
FLAG_CONTROL = 1 << 18
FLAG_OPTION = 1 << 19
FLAG_COMMAND = 1 << 20
_RELEVANT = FLAG_SHIFT | FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND  # ignores caps lock, fn, ...
HOTKEY_FLAGS = FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND


def _matches(expected_keycode: int, keycode: int, modifier_flags: int, is_repeat: bool) -> bool:
    return (
        not is_repeat
        and keycode == expected_keycode
        and (modifier_flags & _RELEVANT) == HOTKEY_FLAGS
    )


def is_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return _matches(HOTKEY_KEYCODE, keycode, modifier_flags, is_repeat)


def is_recenter_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return _matches(RECENTER_HOTKEY_KEYCODE, keycode, modifier_flags, is_repeat)


class GlobalHotkey:
    """Calls ``on_pause`` / ``on_recenter`` on the main thread's run loop when pressed."""

    def __init__(
        self,
        on_pause: Callable[[], None],
        on_recenter: Callable[[], None] | None = None,
    ):
        self._on_pause = on_pause
        self._on_recenter = on_recenter
        self._monitor = None

    def install(self) -> bool:
        """Returns False if the monitor could not be installed (menu bar still works)."""
        try:
            import AppKit

            def handler(event):
                try:
                    code = event.keyCode()
                    flags = int(event.modifierFlags())
                    repeat = event.isARepeat()
                    if is_hotkey(code, flags, repeat):
                        self._on_pause()
                    elif self._on_recenter is not None and is_recenter_hotkey(code, flags, repeat):
                        self._on_recenter()
                except Exception:
                    log.exception("hotkey handler failed")

            self._monitor = AppKit.NSEvent.addGlobalMonitorForEventsMatchingMask_handler_(
                AppKit.NSEventMaskKeyDown, handler
            )
        except Exception:
            log.exception("could not install the global hotkey")
            return False
        return self._monitor is not None

    def uninstall(self) -> None:
        if self._monitor is not None:
            try:
                import AppKit

                AppKit.NSEvent.removeMonitor_(self._monitor)
            except Exception:
                log.debug("could not remove hotkey monitor", exc_info=True)
            self._monitor = None
