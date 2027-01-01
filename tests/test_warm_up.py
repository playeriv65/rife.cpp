"""When a speed test begins to count (src/core/warm_up.h), with pretend GPUs"""

import ctypes as c

import pytest
from conftest import built

WARM, COUNT, ENOUGH = range(3)


@pytest.fixture(scope='module')
def core():
    core = c.CDLL(str(built('rife_core')))
    core.warm_up_new.restype = c.c_void_p
    core.warm_up_new.argtypes = c.c_int, c.c_double, c.c_int
    core.warm_up_delete.argtypes = core.warm_up_settled.argtypes = core.warm_up_steady_now.argtypes = (c.c_void_p,)
    core.warm_up_begin.argtypes = core.warm_up_add.argtypes = c.c_void_p, c.c_double, c.c_double
    return core


def doubles(values):
    return (c.c_double * len(values))(*values)


@pytest.mark.parametrize(
    'ms, steady',
    [
        ([1, 1.01, 0.99] * 5, 1),
        ([1] * 9 + [2], 1),  # one hiccup
        ([1, 1.4] * 5, 0),  # another program computes now and then
        ([2 - i / 10 for i in range(10)], 0),  # the clock still rises
        ([], 0),
    ],
)
def test_a_quiet_gpu(core, ms, steady):
    assert core.is_steady(doubles(ms), len(ms)) == steady


class Gpu:
    """Measured on a Quadro RTX 6000 in Chrome: after a rest its clock rises in steps, and stands still in between"""

    def __init__(self, frame=1.0, slow_for=500, noise=lambda n: 1 + 0.004 * (n % 3 - 1)):
        self.frame, self.slow_for, self.noise = frame, slow_for, noise
        self.now, self.busy_since, self.frames = 0.0, 0.0, 0

    def rest(self, ms):
        self.now += ms
        if ms > 1000:
            self.busy_since = self.now

    def compute(self):
        busy = self.now - self.busy_since
        slower = 1 if busy >= self.slow_for else 6 if busy < 0.7 * self.slow_for else 2.5
        ms = self.frame * slower * self.noise(self.frames)
        self.now, self.frames = self.now + ms, self.frames + 1
        return ms


class Test:
    __test__ = False

    def __init__(self, core, gpu, first=1, tick=0.0, brief=0):
        self.core, self.gpu, self.warm_up = core, gpu, core.warm_up_new(first, tick, brief)

    def time(self, span=250):
        """What counts, and ms until then"""
        begin, counted = self.gpu.now, []
        self.core.warm_up_begin(self.warm_up, begin, span)
        since = None
        while True:
            step = self.core.warm_up_add(self.warm_up, ms := self.gpu.compute(), self.gpu.now)
            if step == WARM:
                since = self.gpu.now - begin
                continue
            counted.append(ms)
            if step == ENOUGH:
                return counted, since

    @property
    def settled(self):
        return bool(self.core.warm_up_settled(self.warm_up))


@pytest.mark.parametrize('slow_for', [0, 500, 900])
@pytest.mark.parametrize('frame', [0.8, 12])
def test_times_of_a_low_clock_do_not_count(core, slow_for, frame):
    gpu = Gpu(frame, slow_for)
    test = Test(core, gpu)
    for pause in (0, 200, 3000, 0):  # levels, one of them after its kernels were compiled
        gpu.rest(pause)
        assert max(test.time()[0]) < 1.01 * frame
    assert test.settled


def test_the_long_way_comes_once(core):
    gpu = Gpu()
    test = Test(core, gpu)
    took = []
    for pause in (0, 0, 3000):
        gpu.rest(pause)
        took.append(test.time()[1])
    assert [round(t, -2) for t in took] == [2000, 300, 1000]
    assert round(Test(core, Gpu(), first=0).time()[1], -2) == 1000  # another test was before, nobody knows when


@pytest.mark.parametrize('frame, least, most', [(1, 250, 260), (12, 101, 101), (100, 20, 21), (600, 8, 8)])
def test_one_slow_frame_does_not_decide(core, frame, least, most):
    counted, _ = Test(core, Gpu(frame)).time()
    assert least <= len(counted) <= most


def test_other_programs(core):
    """The times never stay the same: they are taken all the same, once after a long wait, and said to be disturbed"""
    gpu = Gpu(slow_for=0, noise=lambda n: 1 + 0.5 * (n // 3 % 2))
    test = Test(core, gpu)
    assert round(test.time()[1], -2) == 10000 and not test.settled
    assert round(test.time()[1], -2) == 300 and not test.settled


@pytest.mark.parametrize('frame', [1, 12])
def test_a_brief_look(core, frame):
    """At every start of a program: a few times are enough, and nobody waits for other programs to end"""
    quiet, disturbed = Gpu(frame), Gpu(frame, slow_for=0, noise=lambda n: 1 + 0.5 * (n // 3 % 2))
    for gpu, settled in ((quiet, True), (disturbed, False)):
        test = Test(core, gpu, first=0, brief=1)
        counted = [len(test.time(120)[0]) for _ in range(2)]
        assert gpu.now < 1800 and min(counted) >= 8
        assert test.settled == settled


def test_a_browser_that_rounds(core):
    """0.9 and 1.0 ms are the same time where 0.1 ms is the smallest step"""

    class Rounding(Gpu):
        def compute(self):
            return round(super().compute(), 1)

    for tick, settled in ((0, False), (0.1, True)):
        gpu = Rounding(0.95, 0, noise=lambda n: 0.93 if n % 2 else 1.07)
        test = Test(core, gpu, tick=tick)
        test.time()
        assert test.settled == settled


def test_dsp_reuses_rpc_thread_and_signals_on_submitter_after_failure(core):
    assert core.dsp_frames() == 0b1101


def test_a_stuck_dsp_call_is_stopped_even_after_its_last_output(core):
    assert core.dsp_stalled_return()


def test_dsp_must_beat_the_gpu_after_warmup(core):
    """The cold frame and one stall cannot choose the device. Ties stay on GPU."""
    gpu = doubles([500, 10, 11, 9])
    for dsp, faster in [([1, 15, 12, 8], 0), ([1, 10, 10, 10], 0), ([900, 9, 8, 80], 1)]:
        assert core.faster_with_dsp(gpu, doubles(dsp)) == faster


def test_shared_probe_rejects_stale_data_and_partial_writes(core):
    assert core.shared_patterns()


def test_fps_excludes_preparation_and_counts_pauses_between_frames(core):
    core.measured_fps.restype = c.c_double
    assert core.measured_fps() == pytest.approx(3 / 0.130)
