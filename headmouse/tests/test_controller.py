import math
import pathlib

import pytest

from conftest import DT, EXPECTED, SCREEN, TARGETS
from headmouse.config import Config, OneEuroConfig
from headmouse.controller import FACE_LOST_TIMEOUT, State
from headmouse.cursor import VirtualCursor
from headmouse.mapping import Calibration, Mapper
from headmouse.pose import Pose

W, H = SCREEN.width, SCREEN.height
CX, CY = (W - 1) / 2, (H - 1) / 2


def calibrated(make, config=None, **kw):
    ctrl, cursor, sim = make(config, **kw)
    sim.calibrate()
    assert ctrl.state == State.RUNNING
    return ctrl, cursor, sim


# --- start-up
def test_cursor_does_not_move_until_calibration_is_finished(make):
    saved = []
    ctrl, cursor, sim = make(saved=saved)
    assert ctrl.state == State.CALIBRATING
    while ctrl.state == State.CALIBRATING:
        assert cursor.moves == []
        key = ctrl._session.step.key
        sim.frame(Pose(*TARGETS[key]))
    assert ctrl.state == State.RUNNING
    assert cursor.moves == []  # finishing calibration itself does not move it either
    assert saved == [ctrl.config.calibration]
    assert ctrl.config.calibration.yaw_max == pytest.approx(EXPECTED.yaw_max)


def test_nothing_moves_during_calibration_even_with_face_and_pause_ignored(make):
    ctrl, cursor, sim = make()
    sim.hold(0.0, 0.0, 0.5)
    ctrl.request_pause()
    ctrl.request_toggle_pause()
    sim.hold(0.1, 0.1, 0.2)
    assert ctrl.state == State.CALIBRATING and cursor.moves == []


def test_use_saved_calibration_starts_running(make):
    cal = Calibration(0.0, 0.0, -0.3, 0.3, -0.2, 0.2)
    ctrl, cursor, sim = make(Config(calibration=cal), use_saved=True)
    assert ctrl.state == State.RUNNING
    sim.hold(0.0, 0.0, 0.2)
    assert cursor.position() == pytest.approx((CX, CY), abs=1.0)


# --- mapping
def test_synthetic_sequence_is_mapped_through_calibration(make):
    ctrl, cursor, sim = calibrated(make)
    yc, pc = TARGETS["center"]
    r = sim.hold(yc, pc, 1.5)
    assert r.target == pytest.approx((CX, CY), abs=1.0)
    sim.hold(*TARGETS["left"], 2.0)
    assert cursor.position()[0] == pytest.approx(0.0, abs=1.0)
    sim.hold(*TARGETS["right"], 2.0)
    assert cursor.position()[0] == pytest.approx(W - 1, abs=1.0)
    sim.hold(*TARGETS["up"], 2.0)
    assert cursor.position()[1] == pytest.approx(0.0, abs=1.0)
    sim.hold(*TARGETS["down"], 2.0)
    assert cursor.position()[1] == pytest.approx(H - 1, abs=1.0)


def test_cursor_never_leaves_the_screen_even_with_wild_poses(make):
    ctrl, cursor, sim = calibrated(make)
    for yaw, pitch in [(5, 5), (-5, -5), (math.pi, 0), (0, -math.pi)]:
        sim.hold(yaw, pitch, 0.5)
    assert cursor.moves
    for x, y in cursor.moves:
        assert 0 <= x <= W - 1 and 0 <= y <= H - 1


def test_gain_and_curve_from_config_are_used(make):
    ctrl, cursor, sim = calibrated(make, Config(gain_x=2.0, curve=2.0))
    # reuse the same calibration the session produced
    yaw = EXPECTED.yaw_center + 0.5 * (EXPECTED.yaw_max - EXPECTED.yaw_center)
    sim.hold(yaw, EXPECTED.pitch_center, 3.0)
    expected = Mapper(ctrl.config.calibration, 2.0, 1.0, 2.0).to_screen(
        yaw, EXPECTED.pitch_center, W, H
    )
    assert cursor.position()[0] == pytest.approx(expected[0], abs=1.0)
    assert cursor.position()[0] == pytest.approx(CX + (W - 1) / 2 * 1.0, abs=1.0)  # (0.5*2)^2 = 1


def test_smoothing_lags_then_settles(make):
    ctrl, cursor, sim = calibrated(make, Config(one_euro=OneEuroConfig(min_cutoff=1.0, beta=0.0)))
    sim.hold(*TARGETS["center"], 1.0)
    first = sim.hold(*TARGETS["right"], DT)  # one frame after a jump
    assert cursor.position()[0] < W - 1 - 50  # not there yet
    sim.hold(*TARGETS["right"], 4.0)
    assert cursor.position()[0] == pytest.approx(W - 1, abs=2.0)
    assert first.state == State.RUNNING


def test_tiny_jitter_does_not_warp(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 2.0)
    n = len(cursor.moves)
    sim.hold(TARGETS["center"][0] + 1e-6, TARGETS["center"][1], 1.0)
    assert len(cursor.moves) == n


# --- face loss
def test_no_face_holds_position_without_jumping(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["left"], 2.0)
    pos = cursor.position()
    n = len(cursor.moves)
    sim.no_face(FACE_LOST_TIMEOUT - 0.2)
    assert ctrl.state == State.RUNNING and cursor.position() == pos
    sim.no_face(1.0)
    assert ctrl.state == State.FACE_LOST
    assert cursor.position() == pos and len(cursor.moves) == n


def test_face_return_resumes_from_where_the_cursor_was(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["left"], 2.0)
    pos = cursor.position()
    sim.no_face(1.0)
    assert ctrl.state == State.FACE_LOST
    # the head comes back pointing somewhere totally different
    first = sim.frame(Pose(*TARGETS["right"]))
    assert ctrl.state == State.RUNNING
    assert first.target == pytest.approx(pos, abs=1.0)  # no jump
    assert cursor.position() == pytest.approx(pos, abs=1.0)


def test_short_face_dropout_does_not_pause(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    sim.no_face(0.2)
    sim.hold(*TARGETS["center"], 0.5)
    assert ctrl.state == State.RUNNING


# --- pause / resume
def test_paused_means_no_movement_at_all(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    ctrl.request_pause()
    n = len(cursor.moves)
    sim.hold(*TARGETS["right"], 2.0)
    assert ctrl.state == State.PAUSED
    assert len(cursor.moves) == n


def test_pause_takes_effect_immediately_not_next_frame(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    ctrl.request_pause()  # no frame processed in between
    n = len(cursor.moves)
    # even a frame that would move the cursor must not (state change is processed first, but
    # the halt flag already blocks the warp)
    ctrl._track(Pose(*TARGETS["right"]), sim.t + 1)
    assert len(cursor.moves) == n


def test_resume_continues_from_current_cursor_without_jump(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    ctrl.request_pause()
    sim.hold(*TARGETS["left"], 1.0)
    cursor.set_position(700.0, 100.0)  # user used the physical mouse meanwhile
    ctrl.request_resume()
    first = sim.frame(Pose(*TARGETS["left"]))  # head is somewhere else than at pause time
    assert ctrl.state == State.RUNNING
    assert first.target == pytest.approx((700.0, 100.0), abs=1.0)
    sim.hold(*TARGETS["left"], 1.0)
    assert cursor.position() == pytest.approx((700.0, 100.0), abs=2.0)  # still, no drift


def test_after_resume_head_motion_moves_relative_to_the_resume_point(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    ctrl.request_pause()
    sim.hold(*TARGETS["center"], 0.2)
    cursor.set_position(300.0, 300.0)
    ctrl.request_resume()
    sim.hold(*TARGETS["center"], 1.0)
    x0 = cursor.position()[0]
    # head turns a bit to the right: cursor goes right from 300, not to the absolute spot
    sim.hold(TARGETS["center"][0] + 0.05, TARGETS["center"][1], 3.0)
    assert 300.0 < cursor.position()[0] < x0 + 400


def test_offset_fades_so_the_screen_edges_are_reachable_again(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    ctrl.request_pause()
    sim.hold(*TARGETS["center"], 0.1)
    cursor.set_position(100.0, 100.0)
    ctrl.request_resume()
    for _ in range(3):  # sweep left and right a few times
        sim.hold(*TARGETS["left"], 1.5)
        sim.hold(*TARGETS["right"], 1.5)
    sim.hold(*TARGETS["right"], 2.0)
    assert cursor.position()[0] == pytest.approx(W - 1, abs=W * 0.03)
    sim.hold(*TARGETS["left"], 2.0)
    assert cursor.position()[0] == pytest.approx(0.0, abs=W * 0.03)


def test_toggle_pause_roundtrip(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 0.5)
    ctrl.request_toggle_pause()
    sim.frame(Pose(*TARGETS["center"]))
    assert ctrl.state == State.PAUSED
    ctrl.request_toggle_pause()
    sim.frame(Pose(*TARGETS["center"]))
    assert ctrl.state == State.RUNNING
    ctrl.request_toggle_pause()
    ctrl.request_toggle_pause()  # two presses between frames: ends up running again
    sim.frame(Pose(*TARGETS["center"]))
    assert ctrl.state == State.RUNNING


def test_pausing_while_face_is_lost_then_resuming(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["left"], 1.5)
    sim.no_face(1.0)
    assert ctrl.state == State.FACE_LOST
    ctrl.request_pause()
    sim.frame(Pose(*TARGETS["right"]))
    assert ctrl.state == State.PAUSED
    ctrl.request_resume()
    sim.frame(Pose(*TARGETS["right"]))
    assert ctrl.state == State.RUNNING


# --- stop / recalibrate / reload
def test_stop_means_cursor_never_moves_again(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 0.5)
    ctrl.stop()
    n = len(cursor.moves)
    sim.hold(*TARGETS["right"], 1.0)
    ctrl.request_resume()
    sim.hold(*TARGETS["left"], 1.0)
    assert len(cursor.moves) == n


def test_recalibrate_stops_cursor_and_calibrates_again(make):
    saved = []
    ctrl, cursor, sim = calibrated(make, saved=saved)
    sim.hold(*TARGETS["center"], 0.5)
    n = len(cursor.moves)
    ctrl.request_recalibrate()
    sim.hold(*TARGETS["right"], 0.2)
    assert ctrl.state == State.CALIBRATING and len(cursor.moves) == n
    new_targets = {k: (y * 0.5, p * 0.5) for k, (y, p) in TARGETS.items()}
    sim.calibrate(new_targets)
    assert ctrl.state == State.RUNNING and len(saved) == 2
    assert saved[1].yaw_max == pytest.approx(TARGETS["right"][0] * 0.5)


def test_reload_changes_gain_and_filter_live(make):
    ctrl, cursor, sim = calibrated(make)
    sim.hold(*TARGETS["center"], 1.0)
    new = Config(
        gain_x=3.0,
        gain_y=0.5,
        curve=1.5,
        one_euro=OneEuroConfig(2.0, 1.0),
        calibration=ctrl.config.calibration,
    )
    ctrl.request_reload(new)
    sim.hold(*TARGETS["center"], 0.1)
    assert (ctrl.mapper.gain_x, ctrl.mapper.gain_y, ctrl.mapper.curve) == (3.0, 0.5, 1.5)
    assert ctrl._fx.min_cutoff == 2.0 and ctrl._fx.beta == 1.0


def test_reload_during_calibration_keeps_the_running_calibration_session(make):
    ctrl, cursor, sim = make()
    sim.hold(0.0, 0.0, 0.1)
    ctrl.request_reload(Config(gain_x=2.0))
    sim.calibrate()
    assert ctrl.state == State.RUNNING and ctrl.mapper.gain_x == 2.0
    assert ctrl.config.calibration.yaw_max == pytest.approx(EXPECTED.yaw_max)


def test_failing_save_does_not_break_the_app(make):
    def boom(cal):
        raise OSError("disk full")

    events = []
    ctrl, cursor, sim = make(events=events)
    ctrl._save_calibration = boom
    sim.calibrate()
    assert ctrl.state == State.RUNNING
    assert any(kind == "error" for kind, _ in events)


def test_status_text_reflects_state(make):
    ctrl, cursor, sim = make()
    sim.frame(None)
    assert ctrl.status.startswith("Calibrating")
    sim.calibrate()
    assert ctrl.status == "Running"
    ctrl.request_pause()
    sim.frame(None)
    assert ctrl.status == "Paused"


# --- safety
def test_virtual_cursor_clamps():
    c = VirtualCursor(SCREEN)
    c.move_to(-50, 9999)
    assert c.position() == (0.0, H - 1)


def test_source_never_synthesizes_clicks_drags_or_scrolls():
    src = "\n".join(
        p.read_text() for p in pathlib.Path(__file__).parents[1].glob("src/headmouse/*.py")
    )
    for forbidden in (
        "CGEventPost",
        "CGEventCreateMouseEvent",
        "CGEventCreateScrollWheelEvent",
        "kCGEventLeftMouse",
        "kCGEventRightMouse",
        "kCGEventOtherMouse",
        "kCGEventScrollWheel",
        "CGEventPostToPid",
        "pyautogui",
    ):
        assert forbidden not in src, forbidden
    assert "CGWarpMouseCursorPosition" in src
