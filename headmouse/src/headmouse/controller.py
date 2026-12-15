"""Per-frame control logic: calibration, pause/resume, face-loss handling, smoothing, warping.

Everything here is camera- and screen-agnostic (a ``Cursor`` backend is injected) so it can be
unit-tested with synthetic yaw/pitch sequences. :meth:`Controller.process` is meant to be called
from a single worker thread once per camera frame; the ``request_*`` methods are thread-safe and
can be called from the menu bar / hotkey threads.
"""

from __future__ import annotations

import enum
import logging
import threading
from collections.abc import Callable
from dataclasses import dataclass

from .calibration import CalibrationSession
from .config import Config
from .cursor import Cursor
from .filters import OneEuroFilter
from .mapping import Calibration, Mapper, normalized_to_point, point_to_normalized
from .pose import Pose

log = logging.getLogger(__name__)

FACE_LOST_TIMEOUT = 0.5  # seconds without a face before we go into the internal pause
# After a resume the cursor continues from where it was (offset). The offset melts away as the
# head moves, so the absolute mapping (and the screen edges) become reachable again:
# every unit of normalized movement removes REBASE_DECAY of the remaining offset (in the
# exponent), i.e. one full-screen sweep leaves about e**-2 = 13 %.
REBASE_DECAY = 2.0
MIN_WARP_STEP = 0.5  # points; smaller changes are not worth a warp (and let the mouse coexist)


class State(enum.StrEnum):
    CALIBRATING = "calibrating"
    RUNNING = "running"
    PAUSED = "paused"  # by the user (menu / hotkey)
    FACE_LOST = "face_lost"  # internal pause: no face for >= FACE_LOST_TIMEOUT


@dataclass(frozen=True)
class FrameResult:
    state: State
    pose: Pose | None
    norm: tuple[float, float] | None = None  # mapped position as screen fractions (unclamped)
    target: tuple[float, float] | None = None  # point the cursor was asked to go to
    moved: bool = False


EventCallback = Callable[..., None]


class Controller:
    def __init__(
        self,
        config: Config,
        cursor: Cursor,
        *,
        on_event: EventCallback | None = None,
        save_calibration: Callable[[Calibration], None] | None = None,
        use_saved_calibration: bool = False,
        calibration_factory: Callable[[EventCallback], CalibrationSession] | None = None,
    ):
        self._cursor = cursor
        self._on_event = on_event or (lambda *a, **k: None)
        self._save_calibration = save_calibration
        self._calibration_factory = calibration_factory or (lambda cb: CalibrationSession(cb))
        self._lock = threading.Lock()
        self._commands: list[tuple[str, object]] = []
        self._halt = True  # True: never touch the cursor. Guarded by _lock.
        self._stopped = False

        self.config = config
        self.mapper = Mapper(config.calibration, config.gain_x, config.gain_y, config.curve)
        self._fx = OneEuroFilter(config.one_euro.min_cutoff, config.one_euro.beta)
        self._fy = OneEuroFilter(config.one_euro.min_cutoff, config.one_euro.beta)

        self._lost_since: float | None = None
        self._pending: str | None = None  # "fresh" | "rebase": what to do on the next pose
        self._offset = (0.0, 0.0)
        self._last_filtered: tuple[float, float] | None = None
        self._last_target: tuple[float, float] | None = None
        self._session: CalibrationSession | None = None
        self.status = ""
        self.state = State.CALIBRATING

        if use_saved_calibration:
            self._set_state(State.RUNNING)
            self._pending = "fresh"
            self._set_halt(False)
        else:
            self._start_calibration()

    # ------------------------------------------------------------------ thread-safe requests
    def request_pause(self) -> None:
        """Stop moving the cursor *now*; the state change follows with the next frame."""
        with self._lock:
            if self.state == State.CALIBRATING:
                log.info("pause ignored while calibrating")
                return
            self._halt = True
            self._commands.append(("pause", None))

    def request_resume(self) -> None:
        with self._lock:
            self._commands.append(("resume", None))

    def request_toggle_pause(self) -> None:
        with self._lock:
            if self.state == State.CALIBRATING:
                log.info("pause toggle ignored while calibrating")
                return
            # "paused" includes a not-yet-processed pause request
            paused = self._halt
            if not paused:
                self._halt = True
            self._commands.append(("resume" if paused else "pause", None))

    def request_recalibrate(self) -> None:
        with self._lock:
            self._halt = True
            self._commands.append(("recalibrate", None))

    def request_reload(self, config: Config) -> None:
        with self._lock:
            self._commands.append(("reload", config))

    def stop(self) -> None:
        """Permanently stop moving the cursor (quit)."""
        with self._lock:
            self._halt = True
            self._stopped = True

    @property
    def cursor_enabled(self) -> bool:
        return not self._halt

    # ------------------------------------------------------------------ main entry
    def process(self, pose: Pose | None, now: float) -> FrameResult:
        self._drain_commands(now)
        state = self.state

        if state == State.CALIBRATING:
            assert self._session is not None
            self._session.update(pose, now)
            if self._session.result is not None:
                self._finish_calibration(self._session.result)
            return FrameResult(self.state, pose)

        if state == State.PAUSED:
            return FrameResult(state, pose)

        if pose is None:
            if self._lost_since is None:
                self._lost_since = now
            if state == State.RUNNING and now - self._lost_since >= FACE_LOST_TIMEOUT:
                self._set_state(State.FACE_LOST)
            return FrameResult(self.state, None)  # hold: leave the cursor where it is

        self._lost_since = None
        if state == State.FACE_LOST:
            self._pending = "rebase"
            self._set_state(State.RUNNING)
        return self._track(pose, now)

    # ------------------------------------------------------------------ internals
    def _set_halt(self, value: bool) -> None:
        with self._lock:
            self._halt = value or self._stopped

    def _set_state(self, state: State) -> None:
        if state != self.state:
            log.info("state: %s -> %s", self.state.value, state.value)
        self.state = state
        self._update_status()
        self._on_event("state", state=state)

    def _update_status(self) -> None:
        if self.state == State.CALIBRATING and self._session is not None:
            i, n = self._session.progress
            self.status = f"Calibrating {i}/{n}: {self._session.step.prompt}"
        else:
            self.status = {
                State.RUNNING: "Running",
                State.PAUSED: "Paused",
                State.FACE_LOST: "No face (waiting)",
                State.CALIBRATING: "Calibrating",
            }[self.state]

    def _start_calibration(self) -> None:
        def relay(kind: str, **info: object) -> None:
            self._update_status()
            self._on_event("calibration_" + kind, **info)

        self._session = self._calibration_factory(relay)
        self._pending = None
        self._lost_since = None
        self._set_halt(True)
        self._set_state(State.CALIBRATING)

    def _finish_calibration(self, cal: Calibration) -> None:
        self.config = Config(
            camera_index=self.config.camera_index,
            gain_x=self.config.gain_x,
            gain_y=self.config.gain_y,
            curve=self.config.curve,
            one_euro=self.config.one_euro,
            calibration=cal,
            voice_prompts=self.config.voice_prompts,
        )
        self._rebuild()
        self._session = None
        if self._save_calibration is not None:
            try:
                self._save_calibration(cal)
            except Exception as e:  # saving must never take the app down
                log.error("could not save calibration: %s", e)
                self._on_event("error", message=f"Could not save calibration: {e}")
        self._pending = "fresh"
        self._set_halt(False)
        self._set_state(State.RUNNING)

    def _rebuild(self) -> None:
        c = self.config
        self.mapper = Mapper(c.calibration, c.gain_x, c.gain_y, c.curve)
        self._fx.configure(c.one_euro.min_cutoff, c.one_euro.beta)
        self._fy.configure(c.one_euro.min_cutoff, c.one_euro.beta)

    def _drain_commands(self, now: float) -> None:
        with self._lock:
            commands, self._commands = self._commands, []
        for name, arg in commands:
            if name == "pause":
                if self.state in (State.RUNNING, State.FACE_LOST):
                    self._set_state(State.PAUSED)
            elif name == "resume":
                if self.state in (State.PAUSED, State.FACE_LOST):
                    # continue from the current head direction, without a jump
                    self._pending = "rebase"
                    self._lost_since = None
                    self._set_halt(False)
                    self._set_state(State.RUNNING)
                elif self.state == State.RUNNING:
                    self._set_halt(False)
            elif name == "recalibrate":
                self._start_calibration()
            elif name == "reload":
                assert isinstance(arg, Config)
                keep = self.config.calibration if self.state == State.CALIBRATING else None
                self.config = arg
                if keep is not None:
                    self.config = Config(
                        camera_index=arg.camera_index,
                        gain_x=arg.gain_x,
                        gain_y=arg.gain_y,
                        curve=arg.curve,
                        one_euro=arg.one_euro,
                        calibration=keep,
                        voice_prompts=arg.voice_prompts,
                    )
                self._rebuild()
                log.info("config reloaded")

    def _track(self, pose: Pose, now: float) -> FrameResult:
        raw = self.mapper.normalized(pose.yaw, pose.pitch)
        rect = self._cursor.screen()
        origin = (rect.x, rect.y)

        if self._pending is not None:
            self._last_target = None
        if self._pending == "rebase":
            cx, cy = self._cursor.position()
            cn = point_to_normalized(cx, cy, rect.width, rect.height, origin)
            self._offset = (cn[0] - raw[0], cn[1] - raw[1])
            self._fx.reset()
            self._fy.reset()
            self._last_filtered = None
            self._pending = None
        elif self._pending == "fresh":
            self._offset = (0.0, 0.0)
            self._fx.reset()
            self._fy.reset()
            self._last_filtered = None
            self._pending = None

        fx = self._fx(raw[0], now)
        fy = self._fy(raw[1], now)

        if self._last_filtered is not None and self._offset != (0.0, 0.0):
            keep_x = max(0.0, 1.0 - REBASE_DECAY * abs(fx - self._last_filtered[0]))
            keep_y = max(0.0, 1.0 - REBASE_DECAY * abs(fy - self._last_filtered[1]))
            self._offset = (self._offset[0] * keep_x, self._offset[1] * keep_y)
        self._last_filtered = (fx, fy)

        nx, ny = fx + self._offset[0], fy + self._offset[1]
        target = normalized_to_point(nx, ny, rect.width, rect.height, origin)
        moved = self._warp(target)
        return FrameResult(self.state, pose, (nx, ny), target, moved)

    def _warp(self, target: tuple[float, float]) -> bool:
        last = self._last_target
        if (
            last is not None
            and abs(target[0] - last[0]) < MIN_WARP_STEP
            and abs(target[1] - last[1]) < MIN_WARP_STEP
        ):
            return False
        with self._lock:
            if self._halt or self._stopped:
                return False
            self._cursor.move_to(*target)
        self._last_target = target
        return True
