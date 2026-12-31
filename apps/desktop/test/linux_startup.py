"""Smoke-test the packaged Linux player on a private Xvfb display."""

import os
from pathlib import Path
import subprocess
import tempfile
import time

from PIL import ImageGrab


def wait_for_frame(app, size=None):
    # The GTK runner maps the window only after Flutter renders its first frame.
    deadline = time.monotonic() + 40
    state = "no visible Sonara window"
    while time.monotonic() < deadline:
        if app.poll() is not None:
            raise RuntimeError(f"Sonara exited during startup with code {app.returncode}")
        windows = subprocess.run(
            ["xdotool", "search", "--onlyvisible", "--all", "--pid", str(app.pid),
             "--name", "^Sonara$"],
            capture_output=True, text=True, timeout=5,
        ).stdout.splitlines()
        if windows:
            window = windows[0]
            geometry = subprocess.check_output(
                ["xdotool", "getwindowgeometry", "--shell", window], text=True, timeout=5,
            )
            rect = dict(line.split("=", 1) for line in geometry.splitlines())
            x, y, w, h = (int(rect[key]) for key in ("X", "Y", "WIDTH", "HEIGHT"))
            state = f"window size {w}x{h}"
            if w >= 1280 and h >= 800 and (size is None or size == (w, h)):
                # Ignore the title bar and edges. Check content contrast without
                # depending on exact fonts, language or antialiasing.
                bounds = (x + 12, y + 64, x + w - 12, y + h - 12)
                frame = ImageGrab.grab(bbox=bounds, xdisplay=os.environ["DISPLAY"])
                low, high = frame.convert("L").getextrema()
                state += f", luminance {low}..{high}"
                if high - low >= 40:
                    print(f"Rendered {state}")
                    return window
        time.sleep(0.25)
    raise RuntimeError(f"Player did not render the expected UI ({state})")


def main():
    binary = Path(__file__).resolve().parents[1] / "build/linux/x64/release/bundle/sonara"
    with tempfile.TemporaryDirectory(prefix="sonara-startup-") as home:
        env = dict(os.environ, HOME=home, XDG_CONFIG_HOME=f"{home}/config",
                   XDG_CACHE_HOME=f"{home}/cache", XDG_DATA_HOME=f"{home}/data",
                   GDK_BACKEND="x11", LIBGL_ALWAYS_SOFTWARE="1")
        with subprocess.Popen([binary], env=env) as app:
            try:
                window = wait_for_frame(app)
                for width, height in [(1280, 800), (1440, 900)] * 10:
                    subprocess.run(
                        ["xdotool", "windowsize", window, str(width), str(height)],
                        check=True, timeout=5,
                    )
                    time.sleep(0.2)
                    wait_for_frame(app, (width, height))
            finally:
                app.terminate()
                try:
                    app.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    app.kill()


if __name__ == "__main__":
    main()
