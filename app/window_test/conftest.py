def pytest_addoption(parser):
    parser.addoption('--panel', required=True, help='the program rife-player')
    parser.addoption('--shots', help='folder for pictures of the screen')
