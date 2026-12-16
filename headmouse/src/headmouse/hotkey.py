"""Global hotkeys via an NSEvent global monitor, configurable in config.json.

Matching is by physical macOS virtual key code (kVK_*), not by character: with Option held,
keys like "h", "r", "c" produce "˙", "®", "ç" on macOS, which breaks character-based matching.
Needs Input Monitoring / Accessibility permission; without it nothing fires, which is why the
menu bar items and ``headmouse trigger`` CLI commands always work too.
"""

from __future__ import annotations

import logging
import re
import threading
from collections.abc import Callable
from dataclasses import dataclass

log = logging.getLogger(__name__)

# NSEventModifierFlag bits
FLAG_SHIFT = 1 << 17
FLAG_CONTROL = 1 << 18
FLAG_OPTION = 1 << 19
FLAG_COMMAND = 1 << 20
_RELEVANT = FLAG_SHIFT | FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND  # ignores caps lock, fn, ...
HOTKEY_FLAGS = FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND

HOTKEY_LABEL = "⌃⌥⌘H"
PAUSE_HOTKEY_LABEL = HOTKEY_LABEL
HOTKEY_KEYCODE = 4  # kVK_ANSI_H

RECENTER_HOTKEY_LABEL = "⌃⌥⌘R"
RECENTER_HOTKEY_KEYCODE = 15  # kVK_ANSI_R

SIMPLE_CALIBRATE_HOTKEY_LABEL = "⌃⌥⌘C"
SIMPLE_CALIBRATE_HOTKEY_KEYCODE = 8  # kVK_ANSI_C

MAGNET_TOGGLE_HOTKEY_LABEL = "⌃⌥⌘M"
MAGNET_TOGGLE_HOTKEY_KEYCODE = 46  # kVK_ANSI_M

FINE_MODE_HOTKEY_LABEL = "⌃⌥⌘F"
FINE_MODE_HOTKEY_KEYCODE = 3  # kVK_ANSI_F

# macOS HIToolbox/Events.h virtual key codes -> (keycode, canonical display name)
_KEY_TABLE: dict[str, tuple[int, str]] = {
    "a": (0, "A"),
    "s": (1, "S"),
    "d": (2, "D"),
    "f": (3, "F"),
    "h": (4, "H"),
    "g": (5, "G"),
    "z": (6, "Z"),
    "x": (7, "X"),
    "c": (8, "C"),
    "v": (9, "V"),
    "b": (11, "B"),
    "q": (12, "Q"),
    "w": (13, "W"),
    "e": (14, "E"),
    "r": (15, "R"),
    "y": (16, "Y"),
    "t": (17, "T"),
    "1": (18, "1"),
    "2": (19, "2"),
    "3": (20, "3"),
    "4": (21, "4"),
    "6": (22, "6"),
    "5": (23, "5"),
    "=": (24, "="),
    "equal": (24, "="),
    "equals": (24, "="),
    "9": (25, "9"),
    "7": (26, "7"),
    "-": (27, "-"),
    "minus": (27, "-"),
    "8": (28, "8"),
    "0": (29, "0"),
    "]": (30, "]"),
    "rightbracket": (30, "]"),
    "o": (31, "O"),
    "u": (32, "U"),
    "[": (33, "["),
    "leftbracket": (33, "["),
    "i": (34, "I"),
    "p": (35, "P"),
    "return": (36, "↩"),
    "enter": (36, "↩"),
    "l": (37, "L"),
    "j": (38, "J"),
    "'": (39, "'"),
    "quote": (39, "'"),
    "k": (40, "K"),
    ";": (41, ";"),
    "semicolon": (41, ";"),
    "\\": (42, "\\"),
    "backslash": (42, "\\"),
    ",": (43, ","),
    "comma": (43, ","),
    "/": (44, "/"),
    "slash": (44, "/"),
    "n": (45, "N"),
    "m": (46, "M"),
    ".": (47, "."),
    "period": (47, "."),
    "tab": (48, "⇥"),
    "space": (49, "Space"),
    "`": (50, "`"),
    "grave": (50, "`"),
    "backtick": (50, "`"),
    "delete": (51, "⌫"),
    "backspace": (51, "⌫"),
    "escape": (53, "⎋"),
    "esc": (53, "⎋"),
    "f17": (64, "F17"),
    "f18": (79, "F18"),
    "f19": (80, "F19"),
    "f20": (90, "F20"),
    "f5": (96, "F5"),
    "f6": (97, "F6"),
    "f7": (98, "F7"),
    "f3": (99, "F3"),
    "f8": (100, "F8"),
    "f9": (101, "F9"),
    "eisu": (102, "英数"),
    "f11": (103, "F11"),
    "kana": (104, "かな"),
    "f13": (105, "F13"),
    "f16": (106, "F16"),
    "f14": (107, "F14"),
    "f10": (109, "F10"),
    "f12": (111, "F12"),
    "f15": (113, "F15"),
    "home": (115, "Home"),
    "pageup": (116, "PgUp"),
    "forwarddelete": (117, "⌦"),
    "f4": (118, "F4"),
    "end": (119, "End"),
    "f2": (120, "F2"),
    "pagedown": (121, "PgDn"),
    "f1": (122, "F1"),
    "left": (123, "←"),
    "right": (124, "→"),
    "down": (125, "↓"),
    "up": (126, "↑"),
}

# Function keys and dedicated IME keys may be bound standalone without modifiers.
_STANDALONE_KEYS: frozenset[int] = frozenset(
    code
    for name, (code, _) in _KEY_TABLE.items()
    if (name.startswith("f") and name[1:].isdigit()) or name in ("eisu", "kana")
)

_MODIFIER_ALIASES: dict[str, int] = {
    "ctrl": FLAG_CONTROL,
    "control": FLAG_CONTROL,
    "ctl": FLAG_CONTROL,
    "^": FLAG_CONTROL,
    "⌃": FLAG_CONTROL,
    "opt": FLAG_OPTION,
    "option": FLAG_OPTION,
    "alt": FLAG_OPTION,
    "⌥": FLAG_OPTION,
    "shift": FLAG_SHIFT,
    "⇧": FLAG_SHIFT,
    "cmd": FLAG_COMMAND,
    "command": FLAG_COMMAND,
    "gui": FLAG_COMMAND,
    "super": FLAG_COMMAND,
    "meta": FLAG_COMMAND,
    "⌘": FLAG_COMMAND,
}

_DISABLED_VALUES = frozenset({"", "none", "off", "disabled", "false"})


class HotkeyError(ValueError):
    """A hotkey specification could not be parsed."""


@dataclass(frozen=True)
class HotkeyBinding:
    keycode: int
    modifiers: int
    label: str

    def matches(self, keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
        return (
            not is_repeat
            and keycode == self.keycode
            and (modifier_flags & _RELEVANT) == self.modifiers
        )


def format_hotkey_label(modifiers: int, key_label: str) -> str:
    prefix = ""
    if modifiers & FLAG_CONTROL:
        prefix += "⌃"
    if modifiers & FLAG_OPTION:
        prefix += "⌥"
    if modifiers & FLAG_SHIFT:
        prefix += "⇧"
    if modifiers & FLAG_COMMAND:
        prefix += "⌘"
    return f"{prefix}{key_label}"


def parse_hotkey(spec: str | None) -> HotkeyBinding | None:
    """Parse a hotkey string like ``'⌃⌥⌘C'``, ``'ctrl+opt+cmd+c'``, ``'F19'``, or ``'none'``.

    Returns ``None`` when the binding is explicitly disabled; raises :class:`HotkeyError` on
    unrecognized modifiers/keys or on unmodified regular character keys.
    """
    if spec is None:
        return None
    if not isinstance(spec, str):
        raise HotkeyError(f"must be a string or null, got {spec!r}")
    text = spec.strip()
    if text.lower() in _DISABLED_VALUES:
        return None

    modifiers = 0
    # Pull leading macOS modifier glyphs (e.g. "⌃⌥⌘C" or "⌃⌥⌘+C").
    i = 0
    while i < len(text) and text[i] in "⌃⌥⇧⌘":
        modifiers |= _MODIFIER_ALIASES[text[i]]
        i += 1
    rest = text[i:].strip()

    # Split remaining "ctrl+opt+cmd+c" / "ctrl-alt-c" tokens, preserving "-" as the minus key
    # when it sits at the end (e.g. "ctrl+opt+cmd+-").
    if rest in ("-", "="):
        tokens = [rest]
    else:
        trailing_minus = rest.endswith(("+-", "--", " -"))
        if trailing_minus:
            rest = rest[:-1]
        tokens = [tok for tok in re.split(r"[+\-\s]+", rest) if tok]
        if trailing_minus:
            tokens.append("-")

    if not tokens:
        raise HotkeyError(f"missing key in {spec!r}")

    for mod_tok in tokens[:-1]:
        low = mod_tok.lower()
        # Allow grouped symbol prefixes like "^" inside tokens too.
        if all(ch in _MODIFIER_ALIASES for ch in low):
            for ch in low:
                modifiers |= _MODIFIER_ALIASES[ch]
            continue
        flag = _MODIFIER_ALIASES.get(low)
        if flag is None:
            raise HotkeyError(f"unknown modifier {mod_tok!r} in {spec!r}")
        modifiers |= flag

    key_tok = tokens[-1].lower()
    if key_tok in _MODIFIER_ALIASES:
        raise HotkeyError(f"missing non-modifier key in {spec!r}")
    entry = _KEY_TABLE.get(key_tok)
    if entry is None:
        raise HotkeyError(f"unknown key {tokens[-1]!r} in {spec!r}")
    keycode, key_label = entry

    if modifiers == 0 and keycode not in _STANDALONE_KEYS:
        raise HotkeyError(
            f"{spec!r} has no modifier (add Ctrl/Option/Shift/Cmd, or use F1..F20)"
        )

    return HotkeyBinding(
        keycode=keycode,
        modifiers=modifiers,
        label=format_hotkey_label(modifiers, key_label),
    )


DEFAULT_PAUSE_BINDING = HotkeyBinding(HOTKEY_KEYCODE, HOTKEY_FLAGS, PAUSE_HOTKEY_LABEL)
DEFAULT_RECENTER_BINDING = HotkeyBinding(
    RECENTER_HOTKEY_KEYCODE, HOTKEY_FLAGS, RECENTER_HOTKEY_LABEL
)
DEFAULT_SIMPLE_CALIBRATE_BINDING = HotkeyBinding(
    SIMPLE_CALIBRATE_HOTKEY_KEYCODE, HOTKEY_FLAGS, SIMPLE_CALIBRATE_HOTKEY_LABEL
)
DEFAULT_MAGNET_TOGGLE_BINDING = HotkeyBinding(
    MAGNET_TOGGLE_HOTKEY_KEYCODE, HOTKEY_FLAGS, MAGNET_TOGGLE_HOTKEY_LABEL
)
DEFAULT_FINE_MODE_BINDING = HotkeyBinding(
    FINE_MODE_HOTKEY_KEYCODE, HOTKEY_FLAGS, FINE_MODE_HOTKEY_LABEL
)


@dataclass(frozen=True)
class HotkeyBindings:
    pause: HotkeyBinding | None = DEFAULT_PAUSE_BINDING
    recenter: HotkeyBinding | None = DEFAULT_RECENTER_BINDING
    simple_calibrate: HotkeyBinding | None = DEFAULT_SIMPLE_CALIBRATE_BINDING
    magnet_toggle: HotkeyBinding | None = DEFAULT_MAGNET_TOGGLE_BINDING
    fine_mode: HotkeyBinding | None = DEFAULT_FINE_MODE_BINDING


def is_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return DEFAULT_PAUSE_BINDING.matches(keycode, modifier_flags, is_repeat)


def is_recenter_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return DEFAULT_RECENTER_BINDING.matches(keycode, modifier_flags, is_repeat)


def is_simple_calibrate_hotkey(
    keycode: int, modifier_flags: int, is_repeat: bool = False
) -> bool:
    return DEFAULT_SIMPLE_CALIBRATE_BINDING.matches(keycode, modifier_flags, is_repeat)


def is_magnet_toggle_hotkey(
    keycode: int, modifier_flags: int, is_repeat: bool = False
) -> bool:
    return DEFAULT_MAGNET_TOGGLE_BINDING.matches(keycode, modifier_flags, is_repeat)


def is_fine_mode_hotkey(keycode: int, modifier_flags: int, is_repeat: bool = False) -> bool:
    return DEFAULT_FINE_MODE_BINDING.matches(keycode, modifier_flags, is_repeat)


class GlobalHotkey:
    """Calls the configured action callbacks on the main thread's run loop when pressed."""

    def __init__(
        self,
        on_pause: Callable[[], None],
        on_recenter: Callable[[], None] | None = None,
        on_simple_calibrate: Callable[[], None] | None = None,
        on_magnet_toggle: Callable[[], None] | None = None,
        on_fine_mode: Callable[[bool], None] | None = None,
        *,
        bindings: HotkeyBindings | None = None,
    ):
        self._on_pause = on_pause
        self._on_recenter = on_recenter
        self._on_simple_calibrate = on_simple_calibrate
        self._on_magnet_toggle = on_magnet_toggle
        self._on_fine_mode = on_fine_mode
        self._lock = threading.Lock()
        self._bindings = bindings or HotkeyBindings()
        self._monitor = None
        self._key_up_monitor = None
        self._fine_held_keycode: int | None = None

    @property
    def bindings(self) -> HotkeyBindings:
        with self._lock:
            return self._bindings

    def set_bindings(self, bindings: HotkeyBindings) -> None:
        with self._lock:
            self._bindings = bindings
            held = self._fine_held_keycode
        if held is not None:
            binding = bindings.fine_mode
            if binding is None or binding.keycode != held:
                self._release_fine_mode()

    def dispatch(self, keycode: int, modifier_flags: int, is_repeat: bool = False) -> str | None:
        """Match a key event against current bindings and invoke its callback; returns action."""
        with self._lock:
            b = self._bindings
        if b.pause is not None and b.pause.matches(keycode, modifier_flags, is_repeat):
            self._on_pause()
            return "pause"
        if (
            b.recenter is not None
            and self._on_recenter is not None
            and b.recenter.matches(keycode, modifier_flags, is_repeat)
        ):
            self._on_recenter()
            return "recenter"
        if (
            b.simple_calibrate is not None
            and self._on_simple_calibrate is not None
            and b.simple_calibrate.matches(keycode, modifier_flags, is_repeat)
        ):
            self._on_simple_calibrate()
            return "simple_calibrate"
        if (
            b.magnet_toggle is not None
            and self._on_magnet_toggle is not None
            and b.magnet_toggle.matches(keycode, modifier_flags, is_repeat)
        ):
            self._on_magnet_toggle()
            return "magnet_toggle"
        if (
            b.fine_mode is not None
            and self._on_fine_mode is not None
            and b.fine_mode.matches(keycode, modifier_flags, is_repeat)
        ):
            with self._lock:
                already_held = self._fine_held_keycode == keycode
                if not already_held:
                    self._fine_held_keycode = keycode
            if not already_held:
                self._on_fine_mode(True)
            return "fine_mode"
        return None

    def dispatch_key_up(self, keycode: int, modifier_flags: int = 0) -> str | None:
        """Release the hold-to-slow fine mode when its bound key goes up."""
        with self._lock:
            held = self._fine_held_keycode
        if held is None or keycode != held:
            return None
        self._release_fine_mode()
        return "fine_mode_off"

    def _release_fine_mode(self) -> None:
        with self._lock:
            if self._fine_held_keycode is None:
                return
            self._fine_held_keycode = None
            callback = self._on_fine_mode
        if callback is not None:
            callback(False)

    def install(self) -> bool:
        """Returns False if the monitor could not be installed (menu bar still works)."""
        try:
            import AppKit

            def _dispatch_down(event):
                try:
                    self.dispatch(
                        event.keyCode(), int(event.modifierFlags()), event.isARepeat()
                    )
                except Exception:
                    log.exception("hotkey handler failed")

            def _dispatch_up(event):
                try:
                    self.dispatch_key_up(event.keyCode(), int(event.modifierFlags()))
                except Exception:
                    log.exception("hotkey handler failed")

            self._monitor = AppKit.NSEvent.addGlobalMonitorForEventsMatchingMask_handler_(
                AppKit.NSEventMaskKeyDown, _dispatch_down
            )
            self._key_up_monitor = AppKit.NSEvent.addGlobalMonitorForEventsMatchingMask_handler_(
                AppKit.NSEventMaskKeyUp, _dispatch_up
            )
        except Exception:
            log.exception("could not install the global hotkey")
            return False
        return self._monitor is not None and self._key_up_monitor is not None

    def uninstall(self) -> None:
        if self._monitor is not None or self._key_up_monitor is not None:
            try:
                import AppKit

                for monitor in (self._monitor, self._key_up_monitor):
                    if monitor is not None:
                        AppKit.NSEvent.removeMonitor_(monitor)
            except Exception:
                log.debug("could not remove hotkey monitor", exc_info=True)
            self._monitor = None
            self._key_up_monitor = None
