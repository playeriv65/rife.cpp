"""The windows of the panel as the system sees them: X11, Windows or macOS. Mouse and keys come from pynput, pictures of the screen from Pillow."""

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


WINDOWS, MAC = sys.platform == 'win32', sys.platform == 'darwin'
if WINDOWS:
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
        user32.FindWindowW.restype = wintypes.HWND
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

    def beat():
        """Waits for the next picture of the desktop"""
        ctypes.windll.dwmapi.DwmFlush()

    def screens():
        """Every screen and how often it shows a picture in a second"""
        found = []
        call = ctypes.WINFUNCTYPE(
            wintypes.BOOL, wintypes.HMONITOR, wintypes.HDC, ctypes.POINTER(wintypes.RECT), wintypes.LPARAM
        )

        def look(monitor, _, r, __):
            info = ctypes.create_string_buffer(104)  # MONITORINFOEXW: the name of the device is at its end
            ctypes.cast(info, ctypes.POINTER(wintypes.DWORD))[0] = 104
            user32.GetMonitorInfoW(monitor, info)
            mode = ctypes.create_string_buffer(220)  # DEVMODEW: size at byte 68, rate at byte 184
            ctypes.memmove(ctypes.addressof(mode) + 68, ctypes.byref(wintypes.WORD(220)), 2)
            user32.EnumDisplaySettingsW(ctypes.c_wchar_p(info.raw[40:].decode('utf-16le').split('\0')[0]), -1, mode)
            rate = int.from_bytes(mode.raw[184:188], 'little')
            r = r.contents
            found.append((Box(r.left, r.top, r.right - r.left, r.bottom - r.top), rate))
            return True

        user32.EnumDisplayMonitors(None, None, call(look), 0)
        return found

    def place(box):
        """In front of all others, which stay as they are"""
        for order in (-1, -2):  # above everything, and back among the normal ones: on top of them
            user32.SetWindowPos(
                panel(), wintypes.HWND(order), box.x, box.y, box.width, box.height, 0x0010
            )  # not activated

    def is_ours(point):
        """Whether a click there reaches the panel and no window of somebody else"""
        user32.WindowFromPoint.restype = user32.GetAncestor.restype = wintypes.HWND
        return user32.GetAncestor(wintypes.HWND(user32.WindowFromPoint(wintypes.POINT(*point))), 2) == panel()

    def drags_contents(on):
        """Whether a dragged window moves itself, and not a frame of lines until the button is released; returns what it was"""
        before = wintypes.BOOL()
        user32.SystemParametersInfoW(0x0026, 0, ctypes.byref(before), 0)
        user32.SystemParametersInfoW(0x0025, on, None, 0)
        return before.value

    def foreground():
        """Class of the window that the user works with, and where it is"""
        window = user32.GetForegroundWindow()
        name, r = ctypes.create_unicode_buffer(256), wintypes.RECT()
        user32.GetClassNameW(window, name, 256)
        user32.GetWindowRect(window, ctypes.byref(r))
        return name.value, Box(r.left, r.top, r.right - r.left, r.bottom - r.top)

    def resize(width, height):
        user32.SetWindowPos(panel(), None, 0, 0, width, height, 0x0002 | 0x0004)  # not moved, same order

    def close():
        user32.PostMessageW(panel(), 0x0010, 0, 0)

    def screen():
        return Box(0, 0, user32.GetSystemMetrics(0), user32.GetSystemMetrics(1))

    def scale():
        return user32.GetDpiForWindow(panel()) / 96

elif MAC:  # in points, as the mouse counts there
    import ApplicationServices as ax
    import Quartz

    def panel():
        """Our window as the window server lists it"""
        shown = Quartz.kCGWindowListOptionOnScreenOnly | Quartz.kCGWindowListExcludeDesktopElements
        for window in Quartz.CGWindowListCopyWindowInfo(shown, Quartz.kCGNullWindowID):
            if window['kCGWindowOwnerName'] == 'RIFE Kit' and window['kCGWindowBounds']['Height'] > 100:
                return window
        return None

    def _ask(element, name):
        return ax.AXUIElementCopyAttributeValue(element, name, None)[1]

    def _program():
        return ax.AXUIElementCreateApplication(panel()['kCGWindowOwnerPID'])

    def _window():
        """Our window for people who cannot see it, who may also move it; while it turns to full screen there is none"""
        windows = _ask(_program(), 'AXWindows')
        return windows[0] if windows else None

    def to_front():
        """What the Finder does with a program that it starts"""
        ax.AXUIElementSetAttributeValue(_program(), 'AXFrontmost', True)

    def frame():
        bounds = panel()['kCGWindowBounds']
        return Box(*(round(bounds[name]) for name in ('X', 'Y', 'Width', 'Height')))

    def _title():
        """Height of the title bar, which has the red button in its middle; none while and when the window is the screen"""
        window = _window()
        button = window and _ask(window, 'AXCloseButton')
        place, size = (button and _ask(button, name) for name in ('AXPosition', 'AXSize'))
        if not (place and size) or frame() == screen():
            return 0
        middle = ax.AXValueGetValue(place, ax.kAXValueCGPointType, None)[1].y
        return round(2 * (middle + ax.AXValueGetValue(size, ax.kAXValueCGSizeType, None)[1].height / 2 - frame().y))

    def inside():
        window, title = frame(), _title()
        return Box(window.x, window.y + title, window.width, window.height - title)

    def picture():
        """Where the film is, which has the whole window here"""
        return inside()

    def resize(width, height):
        size = ax.AXValueCreate(ax.kAXValueCGSizeType, Quartz.CGSize(width, height + _title()))
        ax.AXUIElementSetAttributeValue(_window(), 'AXSize', size)

    def with_held(held, key):
        """As a keyboard sends it: with the place of the key and the side of the held one, both of which pynput leaves out"""
        place, flags = {'cmd': (0x37, 0x100008), 'shift': (0x38, 0x20002)}[held]
        code = {'p': 0x23, '/': 0x2C, '.': 0x2F}[key]
        for which, down, now in ((place, True, flags), (code, True, flags), (code, False, flags), (place, False, 0)):
            event = Quartz.CGEventCreateKeyboardEvent(None, which, down)
            Quartz.CGEventSetFlags(event, now)
            Quartz.CGEventPost(Quartz.kCGHIDEventTap, event)
            time.sleep(0.02)

    def close():
        ax.AXUIElementPerformAction(_ask(_window(), 'AXCloseButton'), 'AXPress')

    def screen():
        bounds = Quartz.CGDisplayBounds(Quartz.CGMainDisplayID())
        return Box(0, 0, round(bounds.size.width), round(bounds.size.height))

    def scale():
        """Pixels of a point"""
        mode = Quartz.CGDisplayCopyDisplayMode(Quartz.CGMainDisplayID())
        return Quartz.CGDisplayModeGetPixelWidth(mode) / Quartz.CGDisplayModeGetWidth(mode)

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
        return _of_class('Com.playeriv65.rife_kit')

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
