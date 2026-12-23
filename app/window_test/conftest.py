import os
import sys

import pytest


def pytest_addoption(parser):
    parser.addoption('--panel', help='for test_player.py: the program rife-player')
    parser.addoption('--portable', help='for test_package.py: the zip')
    parser.addoption('--setup', help='for test_package.py: the installer')
    parser.addoption('--shots', help='folder for pictures of the screen')


@pytest.fixture
def shot(request):
    def take(name):
        from PIL import ImageGrab

        if folder := request.config.getoption('shots'):
            ImageGrab.grab(xdisplay=None if sys.platform == 'win32' else os.environ['DISPLAY']).save(
                f'{folder}/{name}.png'
            )

    return take
