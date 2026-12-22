"""From the Watch to the wheel, steering rate and angle from the wrist sensors."""

import numpy as np
from scipy.signal import butter, filtfilt

from . import config as C


def lowpass(x, cutoff, fs=C.FS):
    """Zero-phase 2nd order Butterworth low-pass (filtfilt)."""
    b, a = butter(2, cutoff / (fs / 2))
    return filtfilt(b, a, x)


def wrist_axis(t, gyro):
    """Wrist rotation axis, first principal component of the gyroscope in the first AXIS_SECONDS.

    At the start of the session the driver does little else than steer, so the axis doesn't depend on how the Watch is worn.
    """
    first = gyro[t - t[0] <= C.AXIS_SECONDS]
    return np.linalg.svd(first - first.mean(axis=0), full_matrices=False)[2][0]


def plane_basis(axis):
    """Orthonormal basis (e1, e2) of the plane perpendicular to the wrist axis."""
    e1 = np.eye(3)[np.argmin(np.abs(axis))]  # least aligned with the wrist, so the projection never degenerates
    e1 = e1 - (e1 @ axis) * axis
    e1 /= np.linalg.norm(e1)
    return e1, np.cross(axis, e1)


def steering_signals(t, gyro, gravity, roll):
    """Steering rate and angle resampled on a grid at FS Hz.

    The angle is the rotation of gravity around the wrist axis. The steering column is tilted,
    so the angle is absolute and doesn't drift like the integral of the gyroscope.

    Returns:
        (grid, rate in rad/s, angle in rad)
    """
    axis = wrist_axis(t, gyro)
    grid = np.arange(t[0], t[-1], 1 / C.FS)

    rate = gyro @ axis
    roll_rate = np.gradient(np.unwrap(roll), t)
    first = t - t[0] <= C.AXIS_SECONDS
    # the PCA sign is arbitrary, align it with the Watch roll
    if np.corrcoef(rate[first], roll_rate[first])[0, 1] < 0:
        rate = -rate
    rate = np.interp(grid, t, rate)

    e1, e2 = plane_basis(axis)
    angle = np.unwrap(np.arctan2(gravity @ e2, gravity @ e1))
    angle = np.interp(grid, t, angle)
    angle -= np.median(angle)                         # zero = wheel straight
    if np.corrcoef(np.gradient(angle), rate)[0, 1] < 0:  # same direction as the rate
        angle = -angle

    return grid, rate, angle


def slow_steering(angle):
    """Steering filtered at SLOW_HZ and normalized, comparable across sessions and wrists."""
    x = lowpass(angle, C.SLOW_HZ)
    return x / np.percentile(np.abs(x), 95)


def calibration_gain(t, gravity, phase, axis):
    """Wrist gain from the calibration poses.

    It is the rotation measured between the straight pose (phase 1) and the quarter turns (phases 2 and 3),
    divided by CALIBRATION_TARGET. Only the last CALIBRATION_HOLD seconds of each pose are used.

    Returns:
        the gain, NaN if a pose is missing or if it is outside CALIBRATION_GAIN_RANGE
    """
    quarters = [k for k in (2, 3) if (phase == k).any()]
    if not ((phase == 1).any() and quarters):
        return np.nan
    e1, e2 = plane_basis(axis)
    phi = np.unwrap(np.arctan2(gravity @ e2, gravity @ e1))

    def hold(k):
        idx = np.flatnonzero(phase == k)
        return np.median(phi[idx[t[idx] >= t[idx][-1] - C.CALIBRATION_HOLD]])

    straight = hold(1)
    gain = np.mean([abs(np.degrees(hold(k) - straight)) for k in quarters]) / C.CALIBRATION_TARGET
    lo, hi = C.CALIBRATION_GAIN_RANGE
    return gain if lo <= gain <= hi else np.nan


def find_calibration(t, gyro, gravity):
    """Rebuilds the calibration phases in recordings without the calibrationPhase column.

    In the first CALIBRATION_WINDOW seconds it looks for two side poses in opposite directions,
    with the straight pose right before or right after.

    Returns:
        the phase of each sample (0 driving, 1 straight, 2 and 3 the two sides), all 0 if there are no poses
    """
    phase = np.zeros(len(t), dtype=int)
    e1, e2 = plane_basis(wrist_axis(t, gyro))
    phi = np.degrees(np.unwrap(np.arctan2(gravity @ e2, gravity @ e1)))
    still = (np.linalg.norm(gyro, axis=1) < C.CALIBRATION_STILL) & (t - t[0] <= C.CALIBRATION_WINDOW)
    edges = np.flatnonzero(np.diff(np.r_[0, still.astype(int), 0]))
    segments = []                                     # [start, end, angle]
    for a, b in zip(edges[::2], edges[1::2]):
        level = np.median(phi[a:b])
        # two close stretches at the same level are the same pose
        if segments and abs(level - segments[-1][2]) < 10 and t[a] - t[segments[-1][1] - 1] < 1.5:
            segments[-1][1] = b
            segments[-1][2] = np.median(phi[segments[-1][0]:b])
        else:
            segments.append([a, b, level])
    segments = [s for s in segments if t[s[1] - 1] - t[s[0]] >= C.CALIBRATION_MIN_STILL]

    # two consecutive sides in opposite directions, with straight right before or right after
    for i in range(len(segments) - 1):
        for j in (i - 1, i + 2):
            if not 0 <= j < len(segments):
                continue
            d1, d2 = segments[i][2] - segments[j][2], segments[i + 1][2] - segments[j][2]
            if min(abs(d1), abs(d2)) >= C.CALIBRATION_MIN_TURN and d1 * d2 < 0:
                for k, p in ((j, 1), (i, 2), (i + 1, 3)):
                    phase[segments[k][0]:segments[k][1]] = p
                return phase
    return phase


def steer_scale(gain=np.nan, steer_ratio=None):
    """Factor that turns the Watch steering into steering wheel degrees, at the steering ratio of the training set."""
    scale = 1.0 / gain if np.isfinite(gain) else 1.0
    if steer_ratio:
        scale *= C.REFERENCE_STEER_RATIO / steer_ratio
    return scale
