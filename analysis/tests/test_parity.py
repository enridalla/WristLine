import json

import pytest

import synthetic


def test_fixture_shared_with_swift_is_up_to_date():
    saved, current = json.loads(synthetic.FIXTURE.read_text()), synthetic.expected()
    assert len(saved["passes"]) == len(current["passes"])
    for old, new in zip(saved["passes"], current["passes"]):
        assert new == pytest.approx(old, abs=1e-3)
    for name, values in current["signal"].items():
        assert values == pytest.approx(saved["signal"][name])
