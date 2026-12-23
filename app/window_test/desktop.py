"""The windows of the panel as the system sees them: X11 or Windows. Mouse and keys come from pynput, pictures of the screen from Pillow."""

import sys
import time
from dataclasses import dataclass


@dataclass
class Box:
    """In pixels of the screen"""

    x: int
    y: int
    width: int
    height: int

    @property
    def size(self):
        return self.width, self.height

    def at(self, across, down):
        """The point at these shares of width and height; negative numbers are pixels from the right or bottom edge."""
        x = self.width * across if across >= 0 else self.width + across
        y = self.height * down if down >= 0 else self.height + down
        return round(self.x + x), round(self.y + y)


if sys.platform == 'win32':
    import ctypes
    from ctypes import wintypes

    user32 = ctypes.windll.user32
    user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))  # per monitor, version 2: no scaled coordinates

    def _box(window):
        r = wintypes.RECT()
        user32.GetClientRect(window, ctypes.byref(r))
        corner = wintypes.POINT(0, 0)
        user32.ClientToScreen(window, ctypes.byref(corner))
        return Box(corner.x, corner.y, r.right, r.bottom)

    def _windows(parent, wanted):
        found = []
        call = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

        def look(window, _):
            name = ctypes.create_unicode_buffer(256)
            user32.GetClassNameW(window, name, 256)
            if name.value == wanted and user32.IsWindowVisible(window):
                found.append(window)
            return True

        user32.EnumChildWindows(parent, call(look), 0)
        return found

    def top_windows():
        """All that can be seen: handle -> class and title"""
        found = {}
        call = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

        def look(window, _):
            if user32.IsWindowVisible(window):
                name, title = ctypes.create_unicode_buffer(256), ctypes.create_unicode_buffer(256)
                user32.GetClassNameW(window, name, 256)
                user32.GetWindowTextW(window, title, 256)
                found[window] = name.value, title.value
            return True

        user32.EnumWindows(call(look), 0)
        return found

    def panel():
        return user32.FindWindowW('FLUTTER_RUNNER_WIN32_WINDOW', None)

    def inside():
        return _box(panel())

    def picture():
        """Where mpv's own window is, or None"""
        return next(map(_box, _windows(panel(), 'mpv')), None)

    def frame():
        """With title bar and edges"""
        r = wintypes.RECT()
        user32.GetWindowRect(panel(), ctypes.byref(r))
        return Box(r.left, r.top, r.right - r.left, r.bottom - r.top)

    def resize(width, height):
        user32.SetWindowPos(panel(), None, 0, 0, width, height, 0x0002 | 0x0004)  # not moved, same order

    def close():
        user32.PostMessageW(panel(), 0x0010, 0, 0)

    def screen():
        return Box(0, 0, user32.GetSystemMetrics(0), user32.GetSystemMetrics(1))

    def scale():
        return user32.GetDpiForWindow(panel()) / 96

else:
    import os

    from Xlib import X, display, error, protocol

    connection = display.Display()
    root = connection.screen().root

    def _tree(window):
        for child in window.query_tree().children:
            yield child
            yield from _tree(child)

    def _box(window):
        size, corner = window.get_geometry(), root.translate_coords(window, 0, 0)
        return (
            Box(-corner.x, -corner.y, size.width, size.height)
            if corner.x < 0
            else Box(corner.x, corner.y, size.width, size.height)
        )

    def _of_class(name):
        try:
            for window in _tree(root):
                named = (window.get_wm_class() or ('', ''))[1] == name
                if named and window.get_attributes().map_state == X.IsViewable and window.get_geometry().width > 10:
                    return window
        except error.BadWindow:  # gone since it was listed
            return _of_class(name)
        return None

    def panel():
        return _of_class('Com.playeriv65.rife_cpp')

    def inside():
        return _box(panel())

    def picture():
        """Where mpv's own window is, or None"""
        window = _of_class('mpv')
        return window and _box(window)

    frame = inside

    def resize(width, height):
        panel().configure(width=width, height=height)
        connection.flush()

    def close():
        window = panel()
        atoms = [connection.intern_atom(a) for a in ('WM_DELETE_WINDOW', 'WM_PROTOCOLS')]
        window.send_event(
            protocol.event.ClientMessage(window=window, client_type=atoms[1], data=(32, [atoms[0], 0, 0, 0, 0]))
        )
        connection.flush()

    def screen():
        size = root.get_geometry()
        return Box(0, 0, size.width, size.height)

    def scale():
        return int(os.environ.get('GDK_SCALE', 1))


def eventually(value, seconds=10):
    """The first true value; the last one after `seconds`"""
    end = time.monotonic() + seconds
    while not (v := value()) and time.monotonic() < end:
        time.sleep(0.05)
    return v
