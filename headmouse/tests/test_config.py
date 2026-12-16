import json

import pytest

from headmouse.config import (
    Config,
    ConfigError,
    Overrides,
    config_from_dict,
    ensure_config_file,
    has_saved_calibration,
    load_config,
    load_config_state,
    save_calibration,
    write_config,
)
from headmouse.input_guard import InputGuardSettings
from headmouse.mapping import Calibration

CAL = Calibration(
    yaw_center=0.02, pitch_center=-0.01, yaw_min=-0.31, yaw_max=0.4, pitch_min=-0.22, pitch_max=0.19
)


def test_missing_file_gives_defaults(tmp_path):
    cfg = load_config(tmp_path / "nope.json")
    assert cfg == Config()
    assert cfg.gain_x == cfg.gain_y == 0.75
    assert cfg.curve == 1.0
    assert cfg.one_euro.min_cutoff == 0.4
    assert cfg.one_euro.beta == 3.0
    assert cfg.camera_index == 0


def test_spec_example_loads():
    spec = {
        "camera_index": 0,
        "gain_x": 1.0,
        "gain_y": 1.0,
        "curve": 1.0,
        "one_euro": {"min_cutoff": 1.0, "beta": 0.5},
        "calibration": {
            "yaw_center": 0.0,
            "pitch_center": 0.0,
            "yaw_min": -0.35,
            "yaw_max": 0.35,
            "pitch_min": -0.2,
            "pitch_max": 0.2,
        },
    }
    cfg = config_from_dict(spec)
    assert cfg.one_euro.beta == 0.5
    assert cfg.calibration.yaw_max == 0.35


def test_write_then_load_roundtrip(tmp_path):
    path = tmp_path / "sub" / "config.json"
    cfg = Config(camera_index=2, gain_x=1.5, gain_y=0.8, curve=1.7, calibration=CAL)
    write_config(cfg, path)
    assert load_config(path) == cfg


def test_save_calibration_keeps_other_settings_and_unknown_keys(tmp_path):
    path = tmp_path / "config.json"
    path.write_text(json.dumps({"gain_x": 2.5, "note": "mine", "curve": 1.3}))
    save_calibration(CAL, path)
    data = json.loads(path.read_text())
    assert data["gain_x"] == 2.5 and data["note"] == "mine" and data["curve"] == 1.3
    assert load_config(path).calibration == CAL


def test_save_calibration_creates_file(tmp_path):
    path = tmp_path / "new" / "config.json"
    save_calibration(CAL, path)
    assert load_config(path).calibration == CAL


def test_save_calibration_does_not_clobber_broken_file(tmp_path):
    path = tmp_path / "config.json"
    path.write_text("{ not json")
    with pytest.raises(ConfigError):
        save_calibration(CAL, path)
    assert path.read_text() == "{ not json"


def test_save_invalid_calibration_refused(tmp_path):
    with pytest.raises(ConfigError):
        save_calibration(Calibration(yaw_min=0.1), tmp_path / "c.json")


def test_ensure_config_file_creates_defaults_once(tmp_path):
    path = tmp_path / "c.json"
    assert not has_saved_calibration(path)
    ensure_config_file(path)
    assert load_config(path) == Config()
    # A freshly ensured default config file has no saved calibration yet.
    assert not has_saved_calibration(path)
    path.write_text(json.dumps({"gain_x": 3}))
    ensure_config_file(path)
    cfg, has_saved = load_config_state(path)
    assert cfg.gain_x == 3 and not has_saved
    save_calibration(CAL, path)
    cfg2, has_saved2 = load_config_state(path)
    assert has_saved2 and cfg2.calibration == CAL and cfg2.gain_x == 3


@pytest.mark.parametrize(
    "bad",
    [
        [],
        {"gain_x": 0},
        {"gain_y": -1},
        {"curve": "fast"},
        {"gain_x": True},
        {"camera_index": -1},
        {"camera_index": 1.5},
        {"one_euro": {"min_cutoff": 0}},
        {"one_euro": {"beta": -1}},
        {"one_euro": 5},
        {"calibration": {"yaw_min": 0.5}},
        {"calibration": {"pitch_max": "x"}},
        {"voice_prompts": "yes"},
    ],
)
def test_invalid_values_raise(bad):
    with pytest.raises(ConfigError):
        config_from_dict(bad)


def test_invalid_json_raises(tmp_path):
    p = tmp_path / "c.json"
    p.write_text("{")
    with pytest.raises(ConfigError):
        load_config(p)


def test_partial_config_fills_defaults():
    cfg = config_from_dict({"one_euro": {"beta": 2.0}, "calibration": {"yaw_min": -0.5}})
    assert cfg.one_euro.beta == 2.0
    assert cfg.one_euro.min_cutoff == Config().one_euro.min_cutoff
    assert cfg.calibration.yaw_min == -0.5
    assert cfg.calibration.yaw_max == Calibration().yaw_max


def test_overrides_win_and_are_validated():
    base = Config(gain_x=1.0, gain_y=1.0, curve=1.0)
    out = Overrides(gain_x=2.0, min_cutoff=0.5, camera_index=1).apply(base)
    assert out.gain_x == 2.0 and out.gain_y == 1.0
    assert out.one_euro.min_cutoff == 0.5 and out.one_euro.beta == base.one_euro.beta
    assert out.camera_index == 1
    assert Overrides().apply(base) == base
    with pytest.raises(ConfigError):
        Overrides(curve=0).apply(base)
    with pytest.raises(ConfigError):
        Overrides(beta=-1).apply(base)


def test_hotkey_config_load_override_and_disable():
    cfg = config_from_dict(
        {
            "hotkeys": {
                "simple_calibrate": "f19",
                "recenter": "ctrl+shift+r",
                "pause": "none",
            },
            "yaw_half_range": 0.42,
            "pitch_half_range": 0.25,
        }
    )
    assert cfg.hotkeys.warnings == ()
    assert cfg.hotkeys.simple_calibrate == "F19"
    assert cfg.hotkeys.recenter == "⌃⇧R"
    assert cfg.hotkeys.pause == ""
    assert cfg.yaw_half_range == 0.42 and cfg.pitch_half_range == 0.25
    b = cfg.hotkeys.bindings()
    assert b.pause is None
    assert b.simple_calibrate.label == "F19"
    assert b.recenter.label == "⌃⇧R"


def test_invalid_hotkey_config_never_crashes_and_records_warnings():
    # Bad key, unmodified plain letter, and unknown key entry -> warns & falls back to defaults.
    cfg = config_from_dict(
        {
            "hotkeys": {
                "simple_calibrate": "ctrl+banana",
                "pause": "c",
                "extra_action": "f18",
            }
        }
    )
    assert cfg.hotkeys.simple_calibrate == "⌃⌥⌘C"
    assert cfg.hotkeys.pause == "⌃⌥⌘H"
    assert cfg.hotkeys.recenter == "⌃⌥⌘R"
    assert len(cfg.hotkeys.warnings) == 3

    # Non-object hotkeys section also warns instead of crashing startup.
    cfg2 = config_from_dict({"hotkeys": "not-an-object"})
    assert cfg2.hotkeys.simple_calibrate == "⌃⌥⌘C"
    assert cfg2.hotkeys.warnings

    # Conflicting binding: explicit user choice wins over untouched default.
    cfg3 = config_from_dict({"hotkeys": {"pause": "ctrl+opt+cmd+c"}})
    assert cfg3.hotkeys.pause == "⌃⌥⌘C"
    assert cfg3.hotkeys.simple_calibrate == ""
    assert any("conflicts" in w for w in cfg3.hotkeys.warnings)


def test_magnet_section_defaults_round_trip_and_override(tmp_path):
    cfg = config_from_dict({})
    assert cfg.magnet.enabled is True
    assert cfg.magnet.strength == 0.5
    assert cfg.magnet.radius_px == 10
    assert cfg.magnet.release_factor == 1.15
    assert cfg.magnet.poll_ms == 100
    assert cfg.magnet.require_slow is True
    assert cfg.magnet.max_speed_px_per_s == 40
    assert cfg.hotkeys.magnet_toggle == "⌃⌥⌘M"

    custom = config_from_dict(
        {
            "magnet": {
                "enabled": False,
                "strength": 0.25,
                "radius_px": 40,
                "release_factor": 2,
                "poll_ms": 200,
                "require_slow": False,
                "max_speed_px_per_s": 80,
            },
            "hotkeys": {"magnet_toggle": "f18"},
        }
    )
    assert custom.magnet.enabled is False
    assert custom.magnet.strength == 0.25
    assert custom.magnet.radius_px == 40
    assert custom.magnet.release_factor == 2.0
    assert custom.magnet.poll_ms == 200
    assert custom.magnet.require_slow is False
    assert custom.magnet.max_speed_px_per_s == 80
    assert custom.hotkeys.magnet_toggle == "F18"

    path = tmp_path / "config.json"
    write_config(custom, path)
    loaded = load_config(path)
    assert loaded.magnet == custom.magnet
    assert loaded.hotkeys.magnet_toggle == "F18"

    forced = Overrides(magnet_enabled=True).apply(custom)
    assert forced.magnet.enabled is True
    assert forced.magnet.radius_px == 40
    assert Overrides(magnet_enabled=False).apply(Config()).magnet.enabled is False


def test_magnet_section_rejects_bad_values():
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"radius_px": 0}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"release_factor": 0.9}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"poll_ms": -5}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"max_speed_px_per_s": 0}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"enabled": "yes"}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"require_slow": 1}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"strength": -0.01}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"strength": 1.01}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"strength": "half"}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": {"strength": True}})
    with pytest.raises(ConfigError):
        config_from_dict({"magnet": []})


def test_magnet_strength_accepts_the_endpoints():
    assert config_from_dict({"magnet": {"strength": 0.0}}).magnet.strength == 0.0
    assert config_from_dict({"magnet": {"strength": 1.0}}).magnet.strength == 1.0


def test_fine_mode_defaults_round_trip_and_follow_hotkey_config(tmp_path):
    cfg = config_from_dict({})
    assert cfg.fine_mode.enabled is True
    assert cfg.fine_mode.gain == 0.4
    assert cfg.hotkeys.fine_mode == "⌃⌥⌘F"
    assert cfg.hotkeys.bindings().fine_mode.label == "⌃⌥⌘F"

    custom = config_from_dict(
        {
            "fine_mode": {"enabled": False, "gain": 0.1},
            "hotkeys": {"fine_mode": "f20"},
        }
    )
    assert custom.fine_mode.enabled is False
    assert custom.fine_mode.gain == 0.1
    assert custom.hotkeys.fine_mode == "F20"
    assert custom.hotkeys.bindings().fine_mode.label == "F20"

    path = tmp_path / "config.json"
    write_config(custom, path)
    loaded = load_config(path)
    assert loaded.fine_mode == custom.fine_mode
    assert loaded.hotkeys.fine_mode == "F20"


def test_fine_mode_rejects_bad_values():
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": {"enabled": "yes"}})
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": {"gain": 0}})
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": {"gain": -0.25}})
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": {"gain": "slow"}})
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": {"gain": True}})
    with pytest.raises(ConfigError):
        config_from_dict({"fine_mode": []})


def test_too_small_half_ranges_rejected():
    with pytest.raises(ConfigError):
        config_from_dict({"yaw_half_range": 0.01})
    with pytest.raises(ConfigError):
        config_from_dict({"pitch_half_range": 0.0})


def test_input_guard_defaults_round_trip_and_override(tmp_path):
    cfg = config_from_dict({})
    assert cfg.input_guard.enabled is True
    assert cfg.input_guard.timeout_ms == 2000.0
    assert Config().to_dict()["input_guard"] == {"enabled": True, "timeout_ms": 2000.0}

    custom = config_from_dict({"input_guard": {"enabled": False, "timeout_ms": 750}})
    assert custom.input_guard == InputGuardSettings(enabled=False, timeout_ms=750.0)

    partial = config_from_dict({"input_guard": {"timeout_ms": 500}})
    assert partial.input_guard == InputGuardSettings(enabled=True, timeout_ms=500.0)

    path = tmp_path / "config.json"
    write_config(custom, path)
    loaded = load_config(path)
    assert loaded.input_guard == custom.input_guard

    forced = Overrides(input_guard_enabled=False).apply(Config())
    assert forced.input_guard.enabled is False
    assert forced.input_guard.timeout_ms == 2000.0
    forced_on = Overrides(input_guard_enabled=True).apply(custom)
    assert forced_on.input_guard.enabled is True
    assert forced_on.input_guard.timeout_ms == 750.0


@pytest.mark.parametrize(
    "bad",
    [
        {"input_guard": []},
        {"input_guard": "yes"},
        {"input_guard": {"enabled": "yes"}},
        {"input_guard": {"enabled": 1}},
        {"input_guard": {"timeout_ms": 0}},
        {"input_guard": {"timeout_ms": -5}},
        {"input_guard": {"timeout_ms": "fast"}},
        {"input_guard": {"timeout_ms": True}},
        {"input_guard": {"timeout_ms": float("inf")}},
    ],
)
def test_input_guard_rejects_bad_values(bad):
    with pytest.raises(ConfigError) as excinfo:
        config_from_dict(bad)
    assert "input_guard" in str(excinfo.value)


def test_input_guard_config_error_messages_name_the_field():
    with pytest.raises(ConfigError, match=r"'input_guard\.timeout_ms' must be > 0"):
        config_from_dict({"input_guard": {"timeout_ms": 0}})
    with pytest.raises(ConfigError, match=r"'input_guard\.enabled' must be true or false"):
        config_from_dict({"input_guard": {"enabled": "yes"}})
