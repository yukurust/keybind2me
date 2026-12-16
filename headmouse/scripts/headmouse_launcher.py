"""Entry point for the standalone Headmouse.app bundle built by PyInstaller."""

import os
import sys

# PyInstaller's matplotlib runtime hook points MPLCONFIGDIR at a throwaway directory, which
# forces the font cache to be rebuilt on every launch (~5 s). Keep it in a persistent cache.
if getattr(sys, "frozen", False):
    try:
        _mpl_dir = os.path.join(os.path.expanduser("~"), ".cache", "headmouse", "matplotlib")
        os.makedirs(_mpl_dir, exist_ok=True)
        os.environ["MPLCONFIGDIR"] = _mpl_dir
    except OSError:
        pass

if os.environ.get("HEADMOUSE_SMOKE_TEST") == "1":
    from headmouse.smoke import main as smoke_main

    raise SystemExit(smoke_main())

from headmouse.cli import main

if __name__ == "__main__":
    raise SystemExit(main())
