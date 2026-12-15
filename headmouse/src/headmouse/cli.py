"""Command line entry point: ``headmouse`` / ``python -m headmouse``."""

from __future__ import annotations

import argparse
import logging
import signal
import sys
import time
from pathlib import Path

from . import __version__
from .announcer import Announcer
from .config import (
    CONFIG_PATH,
    Config,
    ConfigError,
    Overrides,
    ensure_config_file,
    load_config_state,
    save_calibration,
)
from .controller import Controller
from .cursor import QuartzCursor, ScreenRect, VirtualCursor, primary_display_rect
from .hotkey import HOTKEY_LABEL, RECENTER_HOTKEY_LABEL
from .runner import TrackingLoop

log = logging.getLogger("headmouse")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="headmouse",
        description="Move the macOS cursor to an absolute position given by your head pose. "
        "Moves the cursor only; never clicks.",
    )
    p.add_argument("--config", type=Path, default=CONFIG_PATH, help=f"config file ({CONFIG_PATH})")
    p.add_argument(
        "--camera", type=int, dest="camera_index", help="camera index (config: camera_index)"
    )
    p.add_argument("--gain", type=float, help="gain for both axes (overrides gain_x/gain_y)")
    p.add_argument("--gain-x", type=float, help="horizontal gain; >1 faster, <1 slower")
    p.add_argument("--gain-y", type=float, help="vertical gain; >1 faster, <1 slower")
    p.add_argument("--curve", type=float, help="response curve; >1 = finer near the center")
    p.add_argument("--min-cutoff", type=float, help="One Euro min_cutoff (Hz); lower = smoother")
    p.add_argument("--beta", type=float, help="One Euro beta; higher = less lag when moving")
    p.add_argument(
        "--dry-run",
        action="store_true",
        help="log yaw/pitch and the mapped point, never move the cursor (no menu bar, "
        "no Accessibility permission needed)",
    )
    cal_group = p.add_mutually_exclusive_group()
    cal_group.add_argument(
        "--calibrate",
        action="store_true",
        help="run the 5-point calibration flow on startup",
    )
    cal_group.add_argument(
        "--auto-recenter",
        action="store_true",
        help="on startup, wait for a stable face, prompt 'center' for 1.5s, and capture neutral",
    )
    cal_group.add_argument(
        "--use-saved-calibration",
        action="store_true",
        help="skip startup 5-point calibration (default behavior; kept for compatibility)",
    )
    p.add_argument(
        "--no-menubar",
        action="store_true",
        help="run in the terminal without the menu bar item (stop with Ctrl-C)",
    )
    p.add_argument(
        "--log-interval",
        type=float,
        default=0.2,
        help="seconds between pose log lines in --dry-run / -v (default 0.2)",
    )
    p.add_argument("-v", "--verbose", action="store_true", help="log every pose line while running")
    p.add_argument("--version", action="version", version=f"headmouse {__version__}")
    return p


def overrides_from_args(args: argparse.Namespace) -> Overrides:
    return Overrides(
        camera_index=args.camera_index,
        gain_x=args.gain_x if args.gain_x is not None else args.gain,
        gain_y=args.gain_y if args.gain_y is not None else args.gain,
        curve=args.curve,
        min_cutoff=args.min_cutoff,
        beta=args.beta,
    )


def _make_loader(path: Path, overrides: Overrides):
    def load() -> tuple[Config, bool]:
        cfg, has_saved = load_config_state(path)
        return overrides.apply(cfg), has_saved

    return load


def _startup_message(args: argparse.Namespace, has_saved: bool) -> str:
    if args.calibrate:
        return (
            "headmouse is running in the menu bar (HM). 5-point calibration starts now: "
            "follow the spoken prompts (center, left, right, up, down)."
        )
    if args.auto_recenter:
        return (
            "headmouse is running in the menu bar (HM). Auto-recenter will prompt 'center' "
            f"(1.5s) once your face is stable. ({RECENTER_HOTKEY_LABEL} recenter, "
            f"{HOTKEY_LABEL} pause)"
        )
    if has_saved:
        return (
            "headmouse is running in the menu bar (HM) using saved calibration. "
            f"Look at center and press {RECENTER_HOTKEY_LABEL} to recenter, "
            f"{HOTKEY_LABEL} to pause."
        )
    return (
        "headmouse is running in the menu bar (HM) with default range (neutral set from first "
        f"stable face). Look at center and press {RECENTER_HOTKEY_LABEL} to recenter, "
        f"{HOTKEY_LABEL} to pause."
    )


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        datefmt="%H:%M:%S",
    )

    overrides = overrides_from_args(args)
    load = _make_loader(args.config, overrides)
    try:
        config, has_saved = load()
        if not args.dry_run:
            ensure_config_file(args.config)
    except ConfigError as e:
        print(f"headmouse: config error: {e}", file=sys.stderr)
        return 2
    except OSError as e:
        print(f"headmouse: cannot prepare the config file: {e}", file=sys.stderr)
        return 2

    if args.dry_run:
        try:
            rect = primary_display_rect()
        except Exception:
            rect = ScreenRect(0.0, 0.0, 1512.0, 982.0)
        cursor = VirtualCursor(rect)
    else:
        cursor = QuartzCursor()

    announcer = Announcer(config.voice_prompts)

    def on_event(kind: str, **info: object) -> None:
        announcer.handle(kind, **info)

    controller = Controller(
        config,
        cursor,
        on_event=on_event,
        save_calibration=lambda cal: save_calibration(cal, args.config),
        has_saved_calibration=has_saved,
        calibrate=args.calibrate,
        auto_recenter=args.auto_recenter,
    )
    log_interval = args.log_interval if (args.dry_run or args.verbose) else None
    loop = TrackingLoop(controller, config.camera_index, log_interval=log_interval)

    if args.dry_run or args.no_menubar:
        return _run_console(loop, controller, args)

    from .app import HeadMouseApp

    app = HeadMouseApp(controller, loop, args.config, load)
    loop.on_event = app.on_loop_event
    print(_startup_message(args, has_saved))
    loop.start()
    try:
        app.run()
    finally:
        controller.stop()
        loop.stop()
    return 1 if loop.error else 0


def _run_console(loop: TrackingLoop, controller: Controller, args: argparse.Namespace) -> int:
    def on_loop_event(kind: str, **info: object) -> None:
        if kind in ("camera_error", "fatal"):
            log.error("%s", info.get("message"))

    loop.on_event = on_loop_event

    def quit_handler(*_: object) -> None:
        controller.stop()
        loop.stop(timeout=0)

    signal.signal(signal.SIGINT, quit_handler)
    signal.signal(signal.SIGTERM, quit_handler)
    mode = "DRY RUN (cursor is never moved)" if args.dry_run else "live"
    log.info("headmouse %s, %s. Ctrl-C to quit.", __version__, mode)
    loop.start()
    while not loop.stopped and loop.alive:
        time.sleep(0.2)
    loop.stop()
    return 1 if loop.error else 0


if __name__ == "__main__":
    raise SystemExit(main())
