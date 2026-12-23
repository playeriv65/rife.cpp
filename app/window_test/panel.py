"""The panel with a real mpv in its window. mpv is asked for its state over its own connection."""

import json
import os
import socket
import subprocess
import sys

import desktop
import psutil
from desktop import eventually

WINDOWS = sys.platform == 'win32'


def make_clip(file, size='1280x720', seconds=20):
    """A video on which a counter shows the number of the frame"""
    subprocess.run(
        [os.environ.get('RIFE_FFMPEG', 'ffmpeg'), '-v', 'error', '-f', 'lavfi', '-i', f'testsrc2=size={size}:rate=24:duration={seconds}',
         '-f', 'lavfi', '-i', f'sine=duration={seconds}', '-c:v', 'libx264', '-g', '48', file],
        check=True,
    )  # fmt: skip
    return file


class Panel:
    def __init__(self, program, video):
        self.process = psutil.Popen([program, str(video)])
        self.player = eventually(self._player)
        assert self.player, 'the panel did not start mpv'
        assert eventually(desktop.panel), 'the window did not open'
        address = next(a.split('=', 1)[1] for a in self.player.cmdline() if a.startswith('--input-ipc-server='))
        self.connect(address)

    def _player(self):
        for p in self.process.children(recursive=True):
            try:
                if any(a.startswith('--input-ipc-server=') for a in p.cmdline()) and 'mpv' in p.name():
                    return p
            except psutil.NoSuchProcess:
                pass
        return None

    def connect(self, address):
        def attempt():
            try:
                if WINDOWS:
                    self.write = self.read = open(address, 'r+b', buffering=0)  # noqa: SIM115
                else:
                    s = socket.socket(socket.AF_UNIX)
                    s.connect(address)
                    self.write, self.read = s.makefile('wb', buffering=0), s.makefile('rb')
                return True
            except OSError:
                return False

        assert eventually(attempt)
        self.events = []
        self.command('disable_event', 'all')
        self.command('enable_event', 'playback-restart')

    def command(self, *command):
        self.write.write(json.dumps({'command': command}).encode() + b'\n')
        while True:
            answer = json.loads(self.read.readline())
            if 'error' in answer:
                return answer.get('data')
            self.events.append(answer.get('event'))

    def event(self, name):
        """Waits until mpv has told it since the last call"""
        while name not in self.events:
            self.events.append(json.loads(self.read.readline()).get('event'))
        self.events.clear()

    def __getitem__(self, name):
        return self.command('get_property', name)

    def new_frames(self):
        """What the filter says about itself: that of our mpv as metadata, the one with VapourSynth in a file"""
        said = self['vf-metadata/rife']
        if said:
            return {**said, 'quality': said['quality'] if said['state'] == 'working' else None}
        try:
            with open(json.loads(self['vf'][0]['params']['user-data'])['Status']) as f:
                said = json.load(f)
            return {**said, 'state': 'working' if said['new_frames'] else 'enough'}
        except (IndexError, KeyError, TypeError, OSError, ValueError):
            return {'state': None}

    def halves(self, shot):
        """Waits for the line between the halves of a comparison and returns a picture of the film, without what is around it"""
        picture, space = desktop.picture(), self['osd-dimensions']

        def film():
            image = shot().convert('RGB')
            return image.crop(
                (picture.x + space['ml'], picture.y + space['mt'], picture.x + space['w'] - space['mr'], picture.y + space['h'] - space['mb'])
            )  # fmt: skip

        def line():
            image = film()
            column = image.crop((image.width // 2 - 1, 0, image.width // 2 + 1, image.height)).convert('L')
            return min(column.reduce((2, 16)).getdata()) > 150 and image

        return eventually(line, 20)

    def stop(self):
        for process in (self.process, self.player):
            if process.is_running():
                process.kill()
        psutil.wait_procs([self.process, self.player], 5)

    def shown(self):
        """The size at which mpv draws"""
        d = self['osd-dimensions']
        return d['w'], d['h']

    def fills(self):
        """Whether mpv's window ends at the right and bottom edge of ours and mpv draws in its size"""
        window, picture = desktop.inside(), desktop.picture()
        return (
            picture
            and picture.at(1, 1)[0] == window.at(1, 1)[0]
            and picture.y == window.y
            and self.shown() == picture.size
        )
