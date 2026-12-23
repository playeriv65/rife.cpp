def pytest_addoption(parser):
    parser.addoption('--mpv', help='mpv with the patches')
    parser.addoption('--library', help='librife_stub_shared.so of a build with RIFE_TESTS')
    parser.addoption('--model', help='any model file: its network is not computed')
