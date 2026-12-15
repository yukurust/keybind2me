"""Global pause hotkey (Ctrl+Option+Cmd+H) via an NSEvent global monitor.

Matching is by physical key code, not by character: with Option held, the "h" key produces
"˙" on macOS, which breaks character-based matching. Needs Input Monitoring / Accessibility
permission; without it nothing fires, which is why the menu bar item always works too.
"""

from __future__ import annotations

import logging
from collections.abc import Callable

log = logging.getLogger(__name__)

HOTKEY_LABEL = "⌃⌥⌘H"
HOTKEY_KEYCODE = 4  # kVK_ANSI_H (physical key; same position on ANSI/JIS)

# NSEventModifierFlag bits
FLAG_SHIFT = 1 << 17
FLAG_CONTROL = 1 << 18
FLAG_OPTION = 1 << 19
FLAG_COMMAND = 1 << 20
_RELEVANT = FLAG_SHIFT | FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND  # ignores caps lock, fn, ...
HOTKEY_FLAGS = FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND


def is_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return (
        not is_repeat and keycode == HOTKEY_KEYCODE and (modifier_flags & _RELEVANT) == HOTKEY_FLAGS
    )


class GlobalHotkey:
    """Calls ``callback`` on the main thread's run loop when the hotkey is pressed."""

    def __init__(self, callback: Callable[[], None]):
        self._callback = callback
        self._monitor = None

    def install(self) -> bool:
        """Returns False if the monitor could not be installed (menu bar still works)."""
        try:
            import AppKit

            def handler(event):
                try:
                    if is_hotkey(event.keyCode(), int(event.modifierFlags()), event.isARepeat()):
                        self._callback()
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
