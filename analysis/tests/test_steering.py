import numpy as np
import pytest

from wristline import config as C
from wristline.steering import calibration_gain, steer_scale, steering_signals


def error_in_degrees(drive, gyro, gravity):
    t, _, angle = steering_signals(drive.t, gyro, gravity, drive.roll)
    truth = np.interp(t, drive.t, drive.wheel)
    return np.degrees(np.abs(angle - (truth - np.median(truth)))).max()


def test_recovers_the_wheel_angle(drive):
    assert error_in_degrees(drive, drive.gyro, drive.gravity) < 0.5


def test_does_not_depend_on_how_the_watch_is_worn(drive):
    rotation = np.linalg.qr(np.random.default_rng(1).normal(size=(3, 3)))[0]
    assert error_in_degrees(drive, drive.gyro @ rotation.T, drive.gravity @ rotation.T) < 0.5


def poses(measured_quarter):
    """Straight, right and left, two seconds each, for a wrist that turns less than the wheel."""
    phase = np.repeat([1, 2, 3], 200)
    angle = np.radians(np.select([phase == 1, phase == 2], [0, measured_quarter], -measured_quarter))
    gravity = np.c_[np.full(600, -0.3), 0.954 * np.sin(angle), -0.954 * np.cos(angle)]
    return np.arange(600) / 100, gravity, phase


def test_calibration_measures_the_wrist_gain():
    t, gravity, phase = poses(measured_quarter=72)
    assert calibration_gain(t, gravity, phase, np.array([1.0, 0, 0])) == pytest.approx(0.8)


def test_implausible_calibration_is_rejected():
    t, gravity, phase = poses(measured_quarter=30)
    assert np.isnan(calibration_gain(t, gravity, phase, np.array([1.0, 0, 0])))


def test_steer_scale_corrects_gain_and_ratio():
    assert steer_scale(0.8, C.REFERENCE_STEER_RATIO) == pytest.approx(1.25)
    assert steer_scale(1.0, 2 * C.REFERENCE_STEER_RATIO) == pytest.approx(0.5)
    assert steer_scale() == 1.0
