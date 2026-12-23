import os
import sys

import pytest


def pytest_addoption(parser):
    parser.addoption('--panel', help='for test_player.py: the program RIFE-Kit.exe or rife-kit')
    parser.addoption('--portable', help='for test_package.py: the zip')
    parser.addoption('--setup', help='for test_package.py: the installer')
    parser.addoption(
        '--no-gpu',
        action='store_true',
        help='for test_package.py: no new frames can be made here; everything starts and plays',
    )
    parser.addoption('--shots', help='folder for pictures of the screen')


@pytest.fixture
def shot(request):
    def take(name=None):
        from PIL import ImageGrab

        image = ImageGrab.grab(xdisplay=None if sys.platform == 'win32' else os.environ['DISPLAY'])
        if name and (folder := request.config.getoption('shots')):
            image.save(f'{folder}/{name}.png')
        return image

    return take
