"""Config file (~/.config/headmouse/config.json): load, validate, save."""

from __future__ import annotations

import json
import math
import os
import tempfile
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any

from .mapping import Calibration

CONFIG_PATH = Path.home() / ".config" / "headmouse" / "config.json"

# Defaults for the One Euro filter. The filter runs on normalized screen coordinates
# (1.0 = one full screen width/height), so beta is "extra Hz per screen-width/second".
DEFAULT_MIN_CUTOFF = 1.0
DEFAULT_BETA = 6.0


class ConfigError(ValueError):
    """The config file (or an override) contains something unusable."""


@dataclass(frozen=True)
class OneEuroConfig:
    min_cutoff: float = DEFAULT_MIN_CUTOFF
    beta: float = DEFAULT_BETA


@dataclass(frozen=True)
class Config:
    camera_index: int = 0
    gain_x: float = 1.0
    gain_y: float = 1.0
    curve: float = 1.0
    one_euro: OneEuroConfig = field(default_factory=OneEuroConfig)
    calibration: Calibration = field(default_factory=Calibration)
    # Speak the calibration prompts ("left", "right", ...) with macOS `say`.
    voice_prompts: bool = True

    def to_dict(self) -> dict[str, Any]:
        return {
            "camera_index": self.camera_index,
            "gain_x": self.gain_x,
            "gain_y": self.gain_y,
            "curve": self.curve,
            "one_euro": {
                "min_cutoff": self.one_euro.min_cutoff,
                "beta": self.one_euro.beta,
            },
            "calibration": self.calibration.as_dict(),
            "voice_prompts": self.voice_prompts,
        }


def _number(data: dict[str, Any], key: str, default: float, *, positive: bool = False) -> float:
    value = data.get(key, default)
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ConfigError(f"{key!r} must be a number, got {value!r}")
    if positive and value <= 0:
        raise ConfigError(f"{key!r} must be > 0, got {value!r}")
    return float(value)


def _section(data: dict[str, Any], key: str) -> dict[str, Any]:
    section = data.get(key, {})
    if not isinstance(section, dict):
        raise ConfigError(f"{key!r} must be an object")
    return section


def config_from_dict(data: Any) -> Config:
    """Build a validated Config from parsed JSON. Missing keys take defaults."""
    if not isinstance(data, dict):
        raise ConfigError("top level of the config must be a JSON object")
    defaults = Config()

    camera = data.get("camera_index", defaults.camera_index)
    if isinstance(camera, bool) or not isinstance(camera, int) or camera < 0:
        raise ConfigError(f"'camera_index' must be an integer >= 0, got {camera!r}")

    one_euro_raw = _section(data, "one_euro")
    one_euro = OneEuroConfig(
        min_cutoff=_number(one_euro_raw, "min_cutoff", DEFAULT_MIN_CUTOFF, positive=True),
        beta=_number(one_euro_raw, "beta", DEFAULT_BETA),
    )
    if one_euro.beta < 0:
        raise ConfigError("'beta' must be >= 0")

    cal_raw = _section(data, "calibration")
    base = defaults.calibration
    cal = Calibration(
        yaw_center=_number(cal_raw, "yaw_center", base.yaw_center),
        pitch_center=_number(cal_raw, "pitch_center", base.pitch_center),
        yaw_min=_number(cal_raw, "yaw_min", base.yaw_min),
        yaw_max=_number(cal_raw, "yaw_max", base.yaw_max),
        pitch_min=_number(cal_raw, "pitch_min", base.pitch_min),
        pitch_max=_number(cal_raw, "pitch_max", base.pitch_max),
    )
    problems = cal.problems()
    if problems:
        raise ConfigError("invalid calibration: " + "; ".join(problems))

    voice = data.get("voice_prompts", defaults.voice_prompts)
    if not isinstance(voice, bool):
        raise ConfigError(f"'voice_prompts' must be true or false, got {voice!r}")

    return Config(
        camera_index=camera,
        gain_x=_number(data, "gain_x", defaults.gain_x, positive=True),
        gain_y=_number(data, "gain_y", defaults.gain_y, positive=True),
        curve=_number(data, "curve", defaults.curve, positive=True),
        one_euro=one_euro,
        calibration=cal,
        voice_prompts=voice,
    )


def has_calibration_in_dict(data: Any) -> bool:
    """True when parsed config JSON explicitly carries a non-empty ``calibration`` section."""
    return isinstance(data, dict) and isinstance(data.get("calibration"), dict) and bool(
        data["calibration"]
    )


def load_config_state(path: Path = CONFIG_PATH) -> tuple[Config, bool]:
    """Load ``(config, has_saved_calibration)``.

    A missing file gives ``(Config(), False)``; a file without a ``calibration`` section gives
    ``has_saved_calibration=False``; a broken file raises :class:`ConfigError`.
    """
    try:
        text = Path(path).read_text(encoding="utf-8")
    except FileNotFoundError:
        return Config(), False
    except OSError as e:
        raise ConfigError(f"cannot read {path}: {e}") from e
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        raise ConfigError(f"{path} is not valid JSON: {e}") from e
    return config_from_dict(data), has_calibration_in_dict(data)


def load_config(path: Path = CONFIG_PATH) -> Config:
    """Load the config. A missing file gives defaults; a broken file raises ConfigError."""
    return load_config_state(path)[0]


def has_saved_calibration(path: Path = CONFIG_PATH) -> bool:
    """Whether ``path`` exists and contains a saved calibration."""
    return load_config_state(path)[1]


def _atomic_write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def write_config(config: Config, path: Path = CONFIG_PATH) -> None:
    """Write the whole config file."""
    _atomic_write(Path(path), json.dumps(config.to_dict(), indent=2) + "\n")


def save_calibration(calibration: Calibration, path: Path = CONFIG_PATH) -> None:
    """Store only the calibration, keeping everything else in the file as the user wrote it."""
    path = Path(path)
    problems = calibration.problems()
    if problems:
        raise ConfigError("refusing to save invalid calibration: " + "; ".join(problems))
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ConfigError(f"{path}: top level is not an object; not overwriting it")
    except FileNotFoundError:
        data = Config().to_dict()
    except json.JSONDecodeError as e:
        raise ConfigError(f"{path} is not valid JSON ({e}); not overwriting it") from e
    data["calibration"] = calibration.as_dict()
    _atomic_write(path, json.dumps(data, indent=2) + "\n")


def ensure_config_file(path: Path = CONFIG_PATH) -> None:
    """Create a default config file if none exists (so 'Open config' has something to open).

    Omits ``calibration`` so a freshly created file is not mistaken for a saved calibration
    before any neutral/recenter/calibration has actually been recorded.
    """
    path = Path(path)
    if not path.exists():
        data = Config().to_dict()
        del data["calibration"]
        _atomic_write(path, json.dumps(data, indent=2) + "\n")


@dataclass(frozen=True)
class Overrides:
    """Values given on the command line. They win over the file, including after a reload."""

    camera_index: int | None = None
    gain_x: float | None = None
    gain_y: float | None = None
    curve: float | None = None
    min_cutoff: float | None = None
    beta: float | None = None

    def apply(self, config: Config) -> Config:
        updates: dict[str, Any] = {}
        for key in ("camera_index", "gain_x", "gain_y", "curve"):
            value = getattr(self, key)
            if value is not None:
                updates[key] = value
        out = replace(config, **updates)
        if self.min_cutoff is not None or self.beta is not None:
            out = replace(
                out,
                one_euro=OneEuroConfig(
                    min_cutoff=self.min_cutoff
                    if self.min_cutoff is not None
                    else config.one_euro.min_cutoff,
                    beta=self.beta if self.beta is not None else config.one_euro.beta,
                ),
            )
        for name, value in (
            ("gain_x", out.gain_x),
            ("gain_y", out.gain_y),
            ("curve", out.curve),
            ("min_cutoff", out.one_euro.min_cutoff),
        ):
            if not value > 0:
                raise ConfigError(f"{name} must be > 0, got {value!r}")
        if out.one_euro.beta < 0:
            raise ConfigError("beta must be >= 0")
        if out.camera_index < 0:
            raise ConfigError("camera index must be >= 0")
        return out
