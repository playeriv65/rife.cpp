"""The order in which kernels are compiled, with work that takes no driver"""

import ctypes as c
import threading
import time

import pytest
from conftest import built

THREADS = 3


class Compiler:
    """Every kernel ends when `let` names it"""

    def __init__(self, lib):
        self.lib, self.log, self.saved, self.change = lib, [], [], threading.Condition()
        self.allowed, self.failing, self.free = set(), set(), False
        self.work = c.CFUNCTYPE(c.c_int, c.c_int)(self.compile)
        self.rest = c.CFUNCTYPE(None)(self.save)
        self.handle, self.asked = lib.compiler_new(THREADS, self.rest), lib.asked_new()

    def compile(self, number):
        with self.change:
            self.log.append(number)
            self.change.notify_all()
            self.change.wait_for(lambda: self.free or number in self.allowed, 20)
        return number not in self.failing

    def save(self):
        with self.change:
            self.saved.append(len(self.log))
            self.change.notify_all()

    def add(self, soon, *numbers):
        for n in numbers:
            self.lib.compiler_add(self.handle, self.asked, n, soon, self.work)

    def let(self, *numbers):
        with self.change:
            self.allowed |= set(numbers)
            self.free |= not numbers
            self.change.notify_all()

    def begun(self, count):
        """The first ones, when so many have begun and no more follow"""
        with self.change:
            assert self.change.wait_for(lambda: len(self.log) >= count, 20), self.log
            assert not self.change.wait_for(lambda: len(self.log) > count, 0.1), self.log
        return self.log

    def wait(self, number):
        return self.lib.compiler_wait(self.handle, self.asked, number)

    def close(self):
        if self.handle:
            self.let()
            self.lib.compiler_delete(self.handle)
            self.lib.asked_delete(self.asked)
            self.handle = None


@pytest.fixture
def compiler():
    lib = c.CDLL(str(built('rife_core')))
    lib.compiler_new.restype = lib.asked_new.restype = c.c_void_p
    lib.compiler_new.argtypes = [c.c_int, c.c_void_p]
    lib.compiler_delete.argtypes = lib.asked_delete.argtypes = lib.compiler_stop.argtypes = [c.c_void_p]
    lib.compiler_add.argtypes = [c.c_void_p, c.c_void_p, c.c_int, c.c_int, c.c_void_p]
    lib.compiler_hurry.argtypes = lib.compiler_wait.argtypes = [c.c_void_p, c.c_void_p, c.c_int]
    made = Compiler(lib)
    yield made
    made.close()


def test_what_is_needed_side_by_side_and_the_rest_one_by_one_behind_it(compiler):
    compiler.add(True, 1, 2, 3, 4)
    compiler.add(False, 5, 6)
    assert sorted(compiler.begun(3)) == [1, 2, 3]
    compiler.let(1, 2)
    assert compiler.begun(4)[3] == 4  # and 5 only when 3 and 4 are done
    compiler.let(3, 4)
    assert compiler.begun(5)[4] == 5
    compiler.add(True, 7)  # does not wait for 5
    assert compiler.begun(6)[5] == 7
    compiler.let()
    assert compiler.begun(7)[6] == 6


def test_what_somebody_waits_for_goes_first(compiler):
    compiler.add(False, 1, 2, 3, 4)
    compiler.begun(1)
    compiler.lib.compiler_hurry(compiler.handle, compiler.asked, 4)
    assert compiler.begun(2) == [1, 4]
    waiting = threading.Thread(target=compiler.wait, args=[3])
    waiting.start()
    assert compiler.begun(3) == [1, 4, 3]
    compiler.let(3)
    waiting.join(20)
    assert not waiting.is_alive()


def test_a_failure_reaches_who_waits(compiler):
    compiler.failing = {1}
    compiler.let()
    compiler.add(True, 1, 2)
    assert (compiler.wait(1), compiler.wait(2)) == (0, 1)


def test_saved_after_each_part(compiler):
    compiler.let(1, 2)
    compiler.add(True, 1, 2)
    with compiler.change:
        assert compiler.change.wait_for(lambda: 2 in compiler.saved, 20)  # those that are needed, without the others
    compiler.add(False, 3, 4)
    compiler.let(3)  # not before 4 is there too: 3 alone would be a part
    compiler.begun(4)
    assert set(compiler.saved) <= {1, 2}  # nothing more before the others are done
    compiler.let()
    with compiler.change:
        assert compiler.change.wait_for(lambda: compiler.saved[-1] == 4, 20)


def test_save_waits_for_a_background_kernel_already_in_the_driver(compiler):
    compiler.add(False, 1)
    with compiler.change:
        assert compiler.change.wait_for(lambda: compiler.log == [1], 20)
    compiler.add(True, 2)
    compiler.let(2)
    assert compiler.wait(2)
    compiler.close()  # lets 1 finish and joins both threads
    assert compiler.saved == [2]  # one cache snapshot, once both kernels are done


def test_nothing_new_begins_after_the_end(compiler):
    """What the driver works on cannot be stopped; everything else is forgotten, and what is done is saved"""
    compiler.add(True, 1, 2, 3, 4)
    compiler.add(False, 5)
    compiler.begun(3)
    assert compiler.lib.compiler_stop(compiler.handle) == 3
    assert compiler.wait(4) == 0
    compiler.add(True, 6)
    assert compiler.wait(6) == 0
    begin = time.monotonic()
    compiler.close()
    assert time.monotonic() - begin < 5
    assert sorted(compiler.log) == [1, 2, 3] and compiler.saved[-1] == 3
