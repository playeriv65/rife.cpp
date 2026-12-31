"""What a program of somebody else relies on: mypy reads the types of the Python package (tools/ci.sh lint). Never run."""

from pathlib import Path
from typing import Any, assert_type

import numpy as np
import numpy.typing as npt
import rife


def program(first: npt.NDArray[np.uint8], second: npt.NDArray[np.uint8], model: Path, tensor: Any) -> None:
    between = rife.Interpolator(model, level='720-5', device=-1, off=('correction',))
    assert_type(between(first, second, time=0.25, out=first), npt.NDArray[np.uint8])
    now = between.picture(first, bgr=True)
    assert_type(now, rife.Picture[npt.NDArray[np.uint8]])
    assert_type(between(now, second), npt.NDArray[np.uint8])
    assert_type(between(now, rife.Picture(second)), npt.NDArray[np.uint8])
    for picture in between.frames([first, second], factor=2.5):
        assert_type(picture, npt.NDArray[np.uint8])
    assert_type(between(tensor, tensor), Any)
    assert_type(rife.devices()[0].uuid, str)
    assert_type(rife.count(10, 2.5), int)
