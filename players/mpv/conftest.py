def pytest_addoption(parser):
    parser.addoption('--mpv', help='mpv with the patches')
    parser.addoption('--libmpv', help='the same as a library')
    parser.addoption('--library', help='librife_stub_shared.so of a build with RIFE_TESTS')
    parser.addoption(
        '--model', help='made by tests/test_checks.py: its test picture is the one that the stand-in makes'
    )
