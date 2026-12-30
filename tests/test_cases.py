"""Nobody leaves an engine out of cases.py. Needs no engine, so that it also runs where none is built"""

import cases
import pytest
import test_engine
import test_web


def of(module):
    """The cases that the engine test of a file runs"""
    [marks] = [m for m in module.test_every_case.pytestmark if m.name == 'parametrize' and m.args[0] == 'case']
    return set(marks.args[1])


@pytest.mark.parametrize('module', [test_engine, test_web], ids=lambda m: m.__name__)
def test_every_engine_runs_every_case(module):
    assert of(module) == {*cases.CASES}


def test_every_kind_of_network_is_a_case():
    """Whatever a model file can say of its network: a new kind, made for one engine, comes to all of them"""
    assert {kind for case in cases.CASES.values() for kind in case.structure} == cases.KINDS


def test_exceptions_name_what_exists():
    for engine, case in cases.EXCEPTIONS:
        assert engine in ('vulkan', 'cuda', 'metal', 'processor', 'webgpu') and case in cases.CASES
