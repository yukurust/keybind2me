import pytest

from headmouse import hotkey
from headmouse.hotkey import (
    FINE_MODE_HOTKEY_KEYCODE,
    FLAG_COMMAND,
    FLAG_CONTROL,
    FLAG_OPTION,
    FLAG_SHIFT,
    HOTKEY_KEYCODE,
    RECENTER_HOTKEY_KEYCODE,
    SIMPLE_CALIBRATE_HOTKEY_KEYCODE,
    GlobalHotkey,
    HotkeyBindings,
    HotkeyError,
    is_fine_mode_hotkey,
    is_hotkey,
    is_magnet_toggle_hotkey,
    is_recenter_hotkey,
    is_simple_calibrate_hotkey,
    parse_hotkey,
)

ALL3 = FLAG_CONTROL | FLAG_OPTION | FLAG_COMMAND
CAPS = 1 << 16
FN = 1 << 23


def test_matches_ctrl_opt_cmd_h():
    assert is_hotkey(HOTKEY_KEYCODE, ALL3)


def test_ignores_caps_lock_and_fn_bits():
    assert is_hotkey(HOTKEY_KEYCODE, ALL3 | CAPS | FN | 0x100)


def test_rejects_missing_or_extra_modifiers_wrong_key_and_repeats():
    assert not is_hotkey(HOTKEY_KEYCODE, FLAG_CONTROL | FLAG_OPTION)
    assert not is_hotkey(HOTKEY_KEYCODE, ALL3 | FLAG_SHIFT)
    assert not is_hotkey(HOTKEY_KEYCODE + 1, ALL3)
    assert not is_hotkey(HOTKEY_KEYCODE, 0)
    assert not is_hotkey(HOTKEY_KEYCODE, ALL3, is_repeat=True)


def test_label_documents_the_binding():
    assert hotkey.HOTKEY_LABEL == "⌃⌥⌘H"
    assert hotkey.RECENTER_HOTKEY_LABEL == "⌃⌥⌘R"
    assert hotkey.SIMPLE_CALIBRATE_HOTKEY_LABEL == "⌃⌥⌘C"
    assert hotkey.MAGNET_TOGGLE_HOTKEY_LABEL == "⌃⌥⌘M"
    assert hotkey.FINE_MODE_HOTKEY_LABEL == "⌃⌥⌘F"


def test_matches_ctrl_opt_cmd_r_for_recenter():
    assert is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3)
    assert is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3 | CAPS | FN | 0x100)
    assert not is_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3)
    assert not is_recenter_hotkey(HOTKEY_KEYCODE, ALL3)


def test_matches_ctrl_opt_cmd_c_for_simple_calibrate():
    assert is_simple_calibrate_hotkey(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3)
    assert is_simple_calibrate_hotkey(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3 | CAPS | FN)
    assert not is_simple_calibrate_hotkey(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3, is_repeat=True)
    assert not is_hotkey(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3)
    assert not is_recenter_hotkey(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3)


def test_recenter_hotkey_rejects_missing_or_extra_modifiers_and_repeats():
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, FLAG_CONTROL | FLAG_OPTION)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3 | FLAG_SHIFT)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE + 1, ALL3)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, 0)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3, is_repeat=True)


def test_parse_hotkey_formats_and_standalone_function_keys():
    b1 = parse_hotkey("ctrl+opt+cmd+c")
    b2 = parse_hotkey("⌃⌥⌘C")
    b3 = parse_hotkey("Control-Alt-Gui-C")
    assert b1 == b2 == b3
    assert b1.keycode == SIMPLE_CALIBRATE_HOTKEY_KEYCODE
    assert b1.modifiers == ALL3
    assert b1.label == "⌃⌥⌘C"

    f19 = parse_hotkey("f19")
    assert f19.modifiers == 0 and f19.label == "F19"
    assert f19.matches(80, 0)

    minus = parse_hotkey("ctrl+opt+cmd+-")
    assert minus.label == "⌃⌥⌘-"

    for disabled in (None, "", "none", "OFF", "disabled"):
        assert parse_hotkey(disabled) is None


@pytest.mark.parametrize(
    "bad",
    [
        123,
        "c",  # plain letter without modifier would hijack normal typing
        "space",
        "ctrl+",
        "⌃⌥⌘",
        "hyper+c",
        "ctrl+banana",
    ],
)
def test_parse_hotkey_rejects_invalid_specs(bad):
    with pytest.raises(HotkeyError):
        parse_hotkey(bad)


def test_global_hotkey_dispatch_and_live_rebind():
    fired = []
    gh = GlobalHotkey(
        lambda: fired.append("pause"),
        lambda: fired.append("recenter"),
        lambda: fired.append("simple"),
    )
    assert gh.dispatch(HOTKEY_KEYCODE, ALL3) == "pause"
    assert gh.dispatch(RECENTER_HOTKEY_KEYCODE, ALL3) == "recenter"
    assert gh.dispatch(SIMPLE_CALIBRATE_HOTKEY_KEYCODE, ALL3) == "simple_calibrate"
    assert fired == ["pause", "recenter", "simple"]

    # Rebind simple_calibrate to standalone F19 and disable recenter.
    gh.set_bindings(
        HotkeyBindings(
            pause=parse_hotkey("⌃⇧P"),
            recenter=None,
            simple_calibrate=parse_hotkey("F19"),
        )
    )
    fired.clear()
    assert gh.dispatch(RECENTER_HOTKEY_KEYCODE, ALL3) is None
    assert gh.dispatch(80, 0) == "simple_calibrate"  # kVK_F19 = 80
    assert gh.dispatch(35, FLAG_CONTROL | FLAG_SHIFT) == "pause"  # kVK_ANSI_P = 35
    assert fired == ["simple", "pause"]


def test_magnet_toggle_hotkey_defaults_to_ctrl_opt_cmd_m_and_can_rebind():
    assert is_magnet_toggle_hotkey(46, ALL3)  # kVK_ANSI_M
    assert not is_magnet_toggle_hotkey(46, ALL3, is_repeat=True)
    assert parse_hotkey("⌃⌥⌘M").label == "⌃⌥⌘M"

    fired = []
    gh = GlobalHotkey(
        lambda: fired.append("pause"),
        lambda: fired.append("recenter"),
        lambda: fired.append("simple"),
        lambda: fired.append("magnet"),
    )
    assert gh.dispatch(46, ALL3) == "magnet_toggle"
    assert fired == ["magnet"]

    gh.set_bindings(HotkeyBindings(magnet_toggle=parse_hotkey("F18")))
    fired.clear()
    assert gh.dispatch(46, ALL3) is None
    assert gh.dispatch(79, 0) == "magnet_toggle"  # kVK_F18 = 79
    assert fired == ["magnet"]


def test_fine_mode_hotkey_defaults_to_ctrl_opt_cmd_f_and_can_rebind():
    assert is_fine_mode_hotkey(FINE_MODE_HOTKEY_KEYCODE, ALL3)
    assert is_fine_mode_hotkey(FINE_MODE_HOTKEY_KEYCODE, ALL3 | CAPS | FN)
    assert not is_fine_mode_hotkey(FINE_MODE_HOTKEY_KEYCODE, ALL3, is_repeat=True)
    assert not is_fine_mode_hotkey(3, FLAG_CONTROL | FLAG_OPTION)
    assert parse_hotkey("f20").label == "F20"

    events = []
    gh = GlobalHotkey(
        lambda: None,
        on_fine_mode=lambda active: events.append(active),
    )
    assert gh.dispatch(FINE_MODE_HOTKEY_KEYCODE, ALL3) == "fine_mode"
    assert events == [True]
    # Key repeat while held is ignored and does not re-trigger or re-anchor.
    assert gh.dispatch(FINE_MODE_HOTKEY_KEYCODE, ALL3, is_repeat=True) is None
    assert events == [True]
    assert gh.dispatch_key_up(FINE_MODE_HOTKEY_KEYCODE, ALL3) == "fine_mode_off"
    assert events == [True, False]
    assert gh.dispatch_key_up(FINE_MODE_HOTKEY_KEYCODE, ALL3) is None
    assert events == [True, False]

    # Rebind to standalone F20 (kVK_F20 = 90) and check press/release.
    gh.set_bindings(HotkeyBindings(fine_mode=parse_hotkey("F20")))
    assert gh.dispatch(90, 0) == "fine_mode"
    assert gh.dispatch_key_up(90, 0) == "fine_mode_off"
    assert events == [True, False, True, False]


def test_rebinding_fine_mode_while_held_releases_it():
    events = []
    gh = GlobalHotkey(
        lambda: None,
        on_fine_mode=lambda active: events.append(active),
    )
    assert gh.dispatch(FINE_MODE_HOTKEY_KEYCODE, ALL3) == "fine_mode"
    gh.set_bindings(HotkeyBindings(fine_mode=parse_hotkey("F20")))
    assert events == [True, False]
    assert gh.dispatch_key_up(FINE_MODE_HOTKEY_KEYCODE, ALL3) is None
