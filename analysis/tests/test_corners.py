import numpy as np
import pytest

import synthetic
from wristline import config as C
from wristline import model
from wristline.corners import pass_score


def test_slip_inside_the_deadzone_costs_nothing():
    assert pass_score(C.UNDERSTEER_DEADZONE, C.OVERSTEER_DEADZONE) == 1


def test_score_drops_with_slip():
    scores = pass_score(np.array([1.0, 2.0, 3.0, 6.0]), np.zeros(4))
    assert (np.diff(scores) < 0).all()
    assert scores[-1] < 0.01


def test_finds_every_corner_of_the_full_laps(drive, trained):
    passes = model.analyze(drive.session(), trained)
    corners = {c["id"] for c in trained["templates"][synthetic.TRACK]["corners"]}
    for lap in (1, 2, 3):
        assert set(passes[passes.lap == lap].corner) == corners


def test_countersteer_is_flagged_only_where_it_happens(drive, trained):
    passes = model.analyze(drive.session(), trained).set_index(["lap", "corner"])
    slide = passes.loc[(synthetic.SLIDE_LAP, synthetic.SLIDE_CORNER)]
    same_corner = passes.loc[(synthetic.SLIDE_LAP - 1, synthetic.SLIDE_CORNER)]
    assert slide.os_est > same_corner.os_est + 2
    assert slide.score < same_corner.score


def test_saved_model_loads_back(trained, tmp_path):
    corners = trained["corners"]
    full = dict(trained, corners={c: {k: dict(v) for k, v in cs.items()} for c, cs in corners.items()})
    model.save(full, tmp_path / "model.json", default_gain=0.77)
    loaded, raw = model.load(tmp_path / "model.json")
    assert raw["default_gain"] == 0.77
    assert loaded["slope"] == trained["slope"]
    assert loaded["corners"][synthetic.TRACK][1]["understeer_offset"] == pytest.approx(
        corners[synthetic.TRACK][1]["understeer_offset"])
