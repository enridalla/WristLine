import numpy as np
import pytest

import synthetic
from wristline import config as C
from wristline.steering import slow_steering
from wristline.track import follow, lap_duration, localize


@pytest.fixture(scope="module")
def template(trained):
    return trained["templates"][synthetic.TRACK]


def test_lap_duration(drive, template):
    steer = slow_steering(drive.session().angle)
    assert lap_duration(steer, template["lap_seconds"]) == pytest.approx(template["lap_seconds"], rel=0.01)


def test_follows_the_car_around_the_track(drive, template):
    session = drive.session()
    times, u = localize(session.t, session.angle, template)
    assert np.isfinite(u).mean() > 0.95
    truth = np.interp(times, drive.t, drive.position)
    assert np.nanmax(np.abs(u - truth)) < 0.01


def test_random_steering_is_not_localized(template):
    t = np.arange(0, 400, 1 / C.FS)
    noise = np.cumsum(np.random.default_rng(0).normal(size=len(t)))
    _, u = localize(t, noise, template)
    assert np.isfinite(u).mean() < 0.2


def run(start, seconds, phase, lap):
    times = np.arange(start, start + seconds, C.STEP)
    return times, (phase + (times - start) / lap) % 1


def test_time_lost_in_a_crash_does_not_add_laps():
    lap = 100.0
    before, after = run(0, 60, 0.0, lap), run(90, 60, 0.65, lap)
    times, phase = (np.concatenate(x) for x in zip(before, after))
    u = follow(times, phase, np.ones(len(times)), lap)
    assert u[-1] == pytest.approx(0.65 + (after[0][-1] - 90) / lap)


def test_impossible_jump_ahead_is_dropped():
    lap = 100.0
    before, after = run(0, 60, 0.0, lap), run(65, 60, 0.95, lap)
    times, phase = (np.concatenate(x) for x in zip(before, after))
    u = follow(times, phase, np.ones(len(times)), lap)
    assert np.isnan(u[len(before[0]):]).all()
