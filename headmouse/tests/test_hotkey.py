import pytest

from headmouse import hotkey
from headmouse.hotkey import (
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
