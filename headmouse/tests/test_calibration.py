import pytest

from conftest import DT, EXPECTED, TARGETS, fast_session
from headmouse.calibration import STEPS, CalibrationSession, build_calibration
from headmouse.mapping import Calibration
from headmouse.pose import Pose


def drive(session, pose_for_step, max_frames=5000, t0=0.0):
    t = t0
    for _ in range(max_frames):
        if session.done:
            return t
        t += DT
        session.update(pose_for_step(session.step.key), t)
    raise AssertionError("did not finish")


def test_steps_are_center_left_right_up_down():
    assert [s.key for s in STEPS] == ["center", "left", "right", "up", "down"]


def test_default_timing_is_3s_prep_1_5s_hold():
    s = CalibrationSession()
    assert s.prep_seconds == 3.0 and s.hold_seconds == 1.5


def test_full_run_yields_expected_calibration():
    s = fast_session(None)
    drive(s, lambda k: Pose(*TARGETS[k]))
    for name, value in EXPECTED.as_dict().items():
        assert getattr(s.result, name) == pytest.approx(value)


def test_median_ignores_outliers():
    s = fast_session(None)
    n = {"i": 0}

    def pose(key):
        yaw, pitch = TARGETS[key]
        n["i"] += 1
        if n["i"] % 7 == 0:  # occasional wild frame
            yaw += 3.0
        return Pose(yaw, pitch)

    drive(s, pose)
    assert s.result.yaw_max == pytest.approx(TARGETS["right"][0], abs=0.01)
    assert s.result.yaw_min == pytest.approx(TARGETS["left"][0], abs=0.01)


def test_prep_time_is_not_sampled():
    """What the head does while getting into position must not leak into the result."""
    s = CalibrationSession(None, prep_seconds=1.0, hold_seconds=0.5, min_samples=3)
    t = 0.0
    seen_hold = False
    events = []
    s._emit = lambda kind, **i: events.append(kind)
    while not s.done:
        t += DT
        in_prep = not events or events[-1] in ("step", "retry", "failed")
        key = s.step.key
        yaw, pitch = TARGETS[key]
        # garbage during prep, real value during hold
        s.update(Pose(9.9, 9.9) if in_prep else Pose(yaw, pitch), t)
        seen_hold |= not in_prep
        assert t < 100
    assert seen_hold
    assert s.result.yaw_max == pytest.approx(TARGETS["right"][0])


def test_step_repeats_when_face_missing_during_hold():
    events = []
    s = CalibrationSession(lambda k, **i: events.append(k), 0.3, 0.3, 3)
    t = 0.0
    # center step: no face at all for a while
    while "retry" not in events:
        t += DT
        s.update(None, t)
        assert t < 20
    assert s.step.key == "center" and not s.done
    drive(s, lambda k: Pose(*TARGETS[k]), t0=t)
    assert s.done


def test_unusable_result_restarts_instead_of_finishing():
    events = []
    s = CalibrationSession(lambda k, **i: events.append(k), 0.3, 0.3, 3)
    # the head never moves => no range => failed, restart from the first step
    t = 0.0
    while "failed" not in events:
        t += DT
        s.update(Pose(0.0, 0.0), t)
        assert t < 60
    assert not s.done and s.step.key == "center" and s.error
    drive(s, lambda k: Pose(*TARGETS[k]), t0=t)
    assert s.done


def test_events_order():
    events = []
    s = CalibrationSession(lambda k, **i: events.append(k), 0.3, 0.3, 3)
    drive(s, lambda k: Pose(*TARGETS[k]))
    assert events[0] == "step"
    assert events.count("step") == 5 and events.count("hold") == 5
    assert events[-1] == "done"


def test_build_calibration_uses_the_right_axis_of_each_step():
    cal = build_calibration(
        {
            "center": (0.1, 0.2),
            "left": (-0.5, 9.0),
            "right": (0.6, 9.0),
            "up": (9.0, 0.7),
            "down": (9.0, -0.4),
        }
    )
    assert cal == Calibration(0.1, 0.2, -0.5, 0.6, -0.4, 0.7)
