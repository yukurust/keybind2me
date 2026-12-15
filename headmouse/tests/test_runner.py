import threading
import time

import numpy as np
import pytest

from conftest import SCREEN, TARGETS, fast_session
from headmouse import runner
from headmouse.cli import build_parser, overrides_from_args
from headmouse.config import Config
from headmouse.controller import Controller, State
from headmouse.cursor import VirtualCursor
from headmouse.pose import Pose
from headmouse.runner import TrackingLoop, format_result


class FakeCamera:
    instances = []

    def __init__(self, index, fps=30):
        self.index = index
        self.released = False
        self.opened = True
        FakeCamera.instances.append(self)

    def read(self):
        time.sleep(0.001)
        return np.zeros((4, 4, 3), np.uint8)

    def release(self):
        self.released = True


class ScriptedEstimator:
    """Returns the 'pose the head has' for the current calibration step / afterwards."""

    def __init__(self, controller, after):
        self.controller = controller
        self.after = after
        self.closed = False

    def estimate(self, frame):
        s = self.controller._session
        if s is not None:
            return Pose(*TARGETS[s.step.key])
        return Pose(*self.after)

    def close(self):
        self.closed = True


@pytest.fixture(autouse=True)
def fast_clock(monkeypatch):
    FakeCamera.instances = []
    monkeypatch.setattr(runner, "Camera", FakeCamera)
    monkeypatch.setattr(runner, "TARGET_FPS", 2000)


def test_loop_end_to_end_with_synthetic_frames_and_clean_shutdown():
    cursor = VirtualCursor(SCREEN)
    ctrl = Controller(Config(), cursor, calibration_factory=lambda cb: fast_session(cb))
    est = ScriptedEstimator(ctrl, after=TARGETS["right"])
    loop = TrackingLoop(ctrl, 3, estimator_factory=lambda: est)
    loop.start()
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline and not (ctrl.state == State.RUNNING and cursor.moves):
        time.sleep(0.02)
    time.sleep(0.5)  # let the smoothing settle on the right edge
    assert ctrl.state == State.RUNNING
    assert cursor.position()[0] == pytest.approx(SCREEN.width - 1, abs=3)
    loop.stop()
    assert not loop.alive
    assert FakeCamera.instances[0].index == 3
    assert all(c.released for c in FakeCamera.instances)  # camera released
    assert est.closed
    assert not ctrl.cursor_enabled  # control is switched off at shutdown


def test_paused_loop_skips_detection_and_cursor():
    cursor = VirtualCursor(SCREEN)
    ctrl = Controller(
        Config(), cursor, use_saved_calibration=True, calibration_factory=fast_session
    )
    calls = []

    class Est(ScriptedEstimator):
        def estimate(self, frame):
            calls.append(1)
            return Pose(0.0, 0.0)

    loop = TrackingLoop(ctrl, 0, estimator_factory=lambda: Est(ctrl, (0, 0)))
    loop.start()
    time.sleep(0.3)
    ctrl.request_pause()
    time.sleep(0.2)
    n_calls, n_moves = len(calls), len(cursor.moves)
    time.sleep(0.3)
    loop.stop()
    assert ctrl.state == State.PAUSED
    assert len(calls) == n_calls and len(cursor.moves) == n_moves


def test_camera_that_cannot_open_is_reported_and_cursor_untouched(monkeypatch):
    class Closed(FakeCamera):
        def __init__(self, index, fps=30):
            super().__init__(index, fps)
            self.opened = False

    monkeypatch.setattr(runner, "Camera", Closed)
    cursor = VirtualCursor(SCREEN)
    ctrl = Controller(Config(), cursor, calibration_factory=fast_session)
    events = []
    loop = TrackingLoop(
        ctrl,
        0,
        on_event=lambda k, **i: events.append(k),
        estimator_factory=lambda: ScriptedEstimator(ctrl, (0, 0)),
    )
    loop.start()
    time.sleep(0.4)
    loop.stop()
    assert "camera_error" in events and loop.error
    assert cursor.moves == []
    assert all(c.released for c in FakeCamera.instances)


def test_crash_in_estimator_stops_cursor_control_and_reports():
    cursor = VirtualCursor(SCREEN)
    ctrl = Controller(Config(), cursor, use_saved_calibration=True)

    class Bad:
        def estimate(self, frame):
            raise RuntimeError("boom")

        def close(self):
            pass

    events = []
    loop = TrackingLoop(ctrl, 0, on_event=lambda k, **i: events.append(k), estimator_factory=Bad)
    t = threading.Thread(target=loop.run)
    t.start()
    t.join(5)
    assert not t.is_alive()
    assert "fatal" in events and "boom" in loop.error
    assert not ctrl.cursor_enabled


def test_format_result_is_readable():
    from headmouse.controller import FrameResult

    line = format_result(FrameResult(State.RUNNING, Pose(0.1, -0.05), (0.5, 0.25), (500.0, 150.0)))
    assert "yaw=" in line and "pitch=" in line and "point=(500, 150)" in line
    assert "no face" in format_result(FrameResult(State.FACE_LOST, None))


def test_cli_overrides():
    args = build_parser().parse_args(
        ["--gain", "2", "--gain-y", "0.5", "--curve", "1.5", "--camera", "1"]
    )
    o = overrides_from_args(args)
    assert (o.gain_x, o.gain_y, o.curve, o.camera_index) == (2, 0.5, 1.5, 1)
    assert overrides_from_args(build_parser().parse_args([])).gain_x is None
