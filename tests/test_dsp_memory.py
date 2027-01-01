"""Import a shared buffer on a GPU with the memory table of the Galaxy Z Flip3."""

import ctypes as c
import sys

import pytest
from conftest import built


@pytest.mark.skipif(sys.platform != 'linux', reason='other_device is built on Linux')
def test_shared_memory():
    types = c.CDLL(str(built('other_device'))).shared_types
    assert types(0, 0x7F) == 0
    assert types(0x60, 0x7F) == 0  # protected and lazily allocated
    assert types(0x7F, 0x1A) == 0x1A  # the first external type cannot back a buffer
    assert types(0x02, 0x7F) == 2  # non-coherent is allowed for the external allocation
