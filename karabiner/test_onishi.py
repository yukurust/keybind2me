"""Compare every Command shortcut with the original Onishi key on layer 0."""

import json
from pathlib import Path

rule, = json.loads(Path(__file__).with_name("onishi.json").read_text())["rules"]
conditions = [
    {"type": "device_if", "identifiers": [{"is_built_in_keyboard": True, "is_keyboard": True}]},
    {"type": "variable_if", "name": "cornix_layer", "value": 0},
]
base = {}
shortcuts = {}
for m in rule["manipulators"]:
    assert m["type"] == "basic" and m["conditions"] == conditions
    key = m["from"]["key_code"]
    mods = m["from"]["modifiers"]
    target, = m["to"]
    if "mandatory" in mods:
        side, = mods["mandatory"]
        assert mods["optional"] == ["any"]
        assert target["modifiers"] == [side]
        assert (side, key) not in shortcuts
        shortcuts[side, key] = target["key_code"]
    else:
        assert key not in base
        assert mods == {"optional": ["shift", "caps_lock"] + (["option"] if key in "hjkl" else [])}
        assert set(target) == {"key_code"}
        base[key] = target["key_code"]

assert len(base) == 26 and not set("qpzxcv").intersection(base)
assert shortcuts == {
    (side, key): value
    for side in ("left_command", "right_command")
    for key, value in base.items()
}
