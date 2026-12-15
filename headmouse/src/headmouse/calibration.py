"""Guided calibration: look at center, left, right, up, down; the median of each hold wins."""

from __future__ import annotations

import statistics
from collections.abc import Callable
from dataclasses import dataclass

from .mapping import Calibration
from .pose import Pose

PREP_SECONDS = 3.0  # time to move the head to the target before sampling starts
HOLD_SECONDS = 1.5  # sampling window (median taken)
MIN_SAMPLES = 10  # fewer valid frames than this in a hold => repeat that step


@dataclass(frozen=True)
class Step:
    key: str  # "center", "left", "right", "up", "down"
    prompt: str  # shown on screen
    voice: str  # spoken (macOS `say`)


STEPS: tuple[Step, ...] = (
    Step("center", "Look at the CENTER of the screen", "center"),
    Step("left", "Turn your head to look at the LEFT edge", "left"),
    Step("right", "Turn your head to look at the RIGHT edge", "right"),
    Step("up", "Tilt your head to look at the TOP edge", "up"),
    Step("down", "Tilt your head to look at the BOTTOM edge", "down"),
)

# on_event(kind, **info); kinds: "step", "hold", "retry", "done", "failed"
EventCallback = Callable[..., None]


def build_calibration(medians: dict[str, tuple[float, float]]) -> Calibration:
    """medians: step key -> (yaw, pitch). Only the axis that the step is about is used."""
    return Calibration(
        yaw_center=medians["center"][0],
        pitch_center=medians["center"][1],
        yaw_min=medians["left"][0],
        yaw_max=medians["right"][0],
        pitch_min=medians["down"][1],
        pitch_max=medians["up"][1],
    )


class CalibrationSession:
    """Time-driven state machine. Feed it every frame via :meth:`update`.

    Per step: ``PREP_SECONDS`` of getting into position, then ``HOLD_SECONDS`` of sampling.
    Frames without a face are skipped; a hold with too few samples is repeated.
    """

    def __init__(
        self,
        on_event: EventCallback | None = None,
        prep_seconds: float = PREP_SECONDS,
        hold_seconds: float = HOLD_SECONDS,
        min_samples: int = MIN_SAMPLES,
    ):
        self._emit = on_event or (lambda *a, **k: None)
        self.prep_seconds = prep_seconds
        self.hold_seconds = hold_seconds
        self.min_samples = min_samples
        self._index = 0
        self._phase = "start"  # start -> prep -> hold -> (next step | retry)
        self._phase_started = 0.0
        self._samples: list[tuple[float, float]] = []
        self._medians: dict[str, tuple[float, float]] = {}
        self.result: Calibration | None = None
        self.error: str | None = None

    @property
    def done(self) -> bool:
        return self.result is not None

    @property
    def step(self) -> Step:
        return STEPS[min(self._index, len(STEPS) - 1)]

    @property
    def progress(self) -> tuple[int, int]:
        return self._index + 1, len(STEPS)

    def update(self, pose: Pose | None, now: float) -> None:
        if self.done:
            return
        if self._phase == "start":
            self._begin_prep(now)
            return
        if self._phase == "prep":
            if now - self._phase_started >= self.prep_seconds:
                self._phase = "hold"
                self._phase_started = now
                self._samples = []
                self._emit("hold", step=self.step)
            return
        # hold
        if pose is not None:
            self._samples.append((pose.yaw, pose.pitch))
        if now - self._phase_started >= self.hold_seconds:
            self._finish_hold(now)

    def _begin_prep(self, now: float) -> None:
        self._phase = "prep"
        self._phase_started = now
        self._emit("step", step=self.step, index=self._index, total=len(STEPS))

    def _finish_hold(self, now: float) -> None:
        if len(self._samples) < self.min_samples:
            self._emit("retry", step=self.step, reason="face not visible long enough")
            self._begin_prep(now)
            return
        self._medians[self.step.key] = (
            statistics.median(s[0] for s in self._samples),
            statistics.median(s[1] for s in self._samples),
        )
        self._index += 1
        if self._index < len(STEPS):
            self._begin_prep(now)
            return
        cal = build_calibration(self._medians)
        problems = cal.problems()
        if problems:
            # e.g. the head barely moved, or an edge was looked at in the wrong direction
            self.error = "; ".join(problems)
            self._emit("failed", reason=self.error)
            self._index = 0
            self._medians = {}
            self._begin_prep(now)
            return
        self.result = cal
        self._emit("done", calibration=cal)
