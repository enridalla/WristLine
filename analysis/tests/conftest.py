import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "analysis"), str(ROOT / "analysis" / "tests")]

import synthetic  # noqa: E402


@pytest.fixture(scope="session")
def trained():
    return synthetic.load_model()


@pytest.fixture(scope="session")
def drive(trained):
    return synthetic.drive(trained)
