"""A screen that nobody sees, with a beat: runs a command in the X server of a compositor that refreshes so many times a second.

  python screen.py 2560 1440 100 <command>...

Linux with sway, Xwayland and bwrap. The compositor draws on the CPU; which GPU the command uses is up to its environment. xvfb has no refresh rate: programs wait for nothing there."""

import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

CONFIG = """output HEADLESS-1 mode --custom {width}x{height}@{rate}Hz
output * bg #202020 solid_color
default_border none
exec sh -c 'echo $DISPLAY > "$XDG_RUNTIME_DIR/display"'
"""


def main(width, height, rate, *command):
    # Xwayland wants a folder for its sockets that belongs to root or to us
    if 'RIFE_SCREEN' not in os.environ:
        again = [sys.executable, __file__, width, height, rate, *command]
        os.environ['RIFE_SCREEN'] = '1'
        os.execvp('bwrap', ['bwrap', '--dev-bind', '/', '/', '--tmpfs', '/tmp/.X11-unix', *again])
    with tempfile.TemporaryDirectory() as folder:
        config, display = Path(folder, 'config'), Path(folder, 'display')
        config.write_text(CONFIG.format(width=width, height=height, rate=rate))
        headless = {'WLR_BACKENDS': 'headless', 'WLR_LIBINPUT_NO_DEVICES': '1', 'WLR_RENDERER': 'pixman'}
        environment = {**os.environ, 'XDG_RUNTIME_DIR': folder}
        with open(Path(folder, 'log'), 'w') as log:
            sway = subprocess.Popen(
                ['sway', '--unsupported-gpu', '-c', config], env={**environment, **headless}, stdout=log, stderr=log
            )
        try:
            end = time.monotonic() + 20
            while not display.exists() or not display.read_text().strip():
                if sway.poll() is not None or time.monotonic() > end:
                    sys.exit(Path(folder, 'log').read_text())
                time.sleep(0.1)
            # Without a session bus GTK waits 25 s for one
            here = {'DISPLAY': display.read_text().strip(), 'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent'}
            return subprocess.run(command, env={**environment, **here}).returncode
        finally:
            sway.send_signal(signal.SIGTERM)
            sway.wait(10)


if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
