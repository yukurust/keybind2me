from headmouse import hotkey
from headmouse.hotkey import (
    FLAG_COMMAND,
    FLAG_CONTROL,
    FLAG_OPTION,
    FLAG_SHIFT,
    HOTKEY_KEYCODE,
    RECENTER_HOTKEY_KEYCODE,
    is_hotkey,
    is_recenter_hotkey,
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


def test_matches_ctrl_opt_cmd_r_for_recenter():
    assert is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3)
    assert is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3 | CAPS | FN | 0x100)
    assert not is_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3)
    assert not is_recenter_hotkey(HOTKEY_KEYCODE, ALL3)


def test_recenter_hotkey_rejects_missing_or_extra_modifiers_and_repeats():
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, FLAG_CONTROL | FLAG_OPTION)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3 | FLAG_SHIFT)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE + 1, ALL3)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, 0)
    assert not is_recenter_hotkey(RECENTER_HOTKEY_KEYCODE, ALL3, is_repeat=True)
