"""Session loading and synchronization between Watch and ACC telemetry."""

import re
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

from . import config as C
from .steering import calibration_gain, find_calibration, lowpass, steer_scale, steering_signals, wrist_axis

SLIP = ["tyreSlipAngle_FL", "tyreSlipAngle_FR", "tyreSlipAngle_RL", "tyreSlipAngle_RR"]


@dataclass
class Session:
    """Watch steering on a common grid and, for training, the synchronized ACC telemetry."""
    name: str
    circuit: str
    t: np.ndarray  # s, grid at FS Hz
    rate: np.ndarray  # rad/s
    angle: np.ndarray  # rad
    acc: dict = None  # None without telemetry
    steer_scale: float = 1.0
    calibration_gain: float = np.nan  # NaN without calibration


def find_sessions(folder):
    """Pairs of Watch and ACC files with the same <track>_<n> prefix."""
    def key(path):
        m = re.match(r"([A-Za-z\-]+)_(\d+)", path.name)
        return (m.group(1).lower(), m.group(2)) if m else None
    folder = Path(folder)
    watch = {key(p): p for p in (folder / "Watch").glob("*.csv") if key(p)}
    acc = {key(p): p for p in (folder / "ACC").glob("*.csv") if key(p)}
    pairs = sorted(set(watch) & set(acc))
    if not pairs:
        raise SystemExit(f"No Watch/ACC pairs in {folder}: expected Watch/<track>_<n>_watch.csv "
                         "and ACC/<track>_<n>_acc.csv")
    return [(f"{c}_{n}", c, watch[c, n], acc[c, n]) for c, n in pairs]


def load_all(folder, default_gain=None):
    """Loads all the sessions of a folder with Watch/ and ACC/.

    Sessions without calibration use default_gain. If it isn't given (training set)
    it is the median gain of the calibrated sessions.

    Returns:
        (sessions, gain used for those without calibration)
    """
    sessions = [load_session(*pair) for pair in find_sessions(folder)]
    if default_gain is None:
        gains = [s.calibration_gain for s in sessions if np.isfinite(s.calibration_gain)]
        default_gain = float(np.median(gains)) if gains else 1.0
    for s in sessions:
        if not np.isfinite(s.calibration_gain):
            s.rate, s.angle = s.rate / default_gain, s.angle / default_gain
            s.steer_scale /= default_gain
    return sessions, default_gain


def load_session(name, circuit, watch_file, acc_file):
    """Reads a session, gets the steering from the Watch and puts ACC on the same grid."""
    w, gain, ratio = read_watch(watch_file)
    tw = w["timestamp"].to_numpy()
    gyro = w[["gyroX", "gyroY", "gyroZ"]].to_numpy()
    t, rate, angle = steering_signals(tw, gyro, w[["gravityX", "gravityY", "gravityZ"]].to_numpy(),
                                      w["attRoll"].to_numpy())
    scale = steer_scale(gain, ratio)
    rate, angle = rate * scale, angle * scale

    a = _read(acc_file, ["timestamp", "packetId", "steerAngle", "speedKmh", "normalizedCarPosition",
                         "completedLaps", "currentSectorIndex", "isInPitLane", "accG_x"] + SLIP)
    a = a[a["packetId"].diff().fillna(1) != 0]          # repeated packets

    # the PC and Watch clocks don't match, estimate the offset
    ta = a["timestamp"].to_numpy() + clock_offset(t, rate, a["timestamp"].to_numpy(), a["steerAngle"].to_numpy())
    keep = (t >= ta[0]) & (t <= ta[-1])
    t, rate, angle = t[keep], rate[keep], angle[keep]
    nearest = np.clip(np.searchsorted(ta, t), 0, len(ta) - 1)
    acc = {c: np.interp(t, ta, a[c].to_numpy()) for c in ["steerAngle", "speedKmh", "accG_x"]}
    acc.update({c: np.abs(np.interp(t, ta, a[c].to_numpy())) for c in SLIP})
    acc.update({c: a[c].to_numpy()[nearest] for c in ["normalizedCarPosition", "completedLaps", "currentSectorIndex"]})
    acc["pit"] = a["isInPitLane"].to_numpy()[nearest] > 0
    return Session(name, circuit, t, rate, angle, acc,
                   steer_scale=scale, calibration_gain=gain)


WATCH = ["timestamp", "gyroX", "gyroY", "gyroZ", "gravityX", "gravityY", "gravityZ", "attRoll"]
OPTIONAL = ["calibrationPhase", "steerRatio"]      # missing without calibration


def read_watch(path):
    """Reads the Watch CSV and separates driving from the calibration poses.

    Returns:
        (driving samples, wrist gain, steering ratio)
    """
    header = pd.read_csv(path, nrows=0).columns
    w = _read(path, WATCH + [c for c in OPTIONAL if c in header])
    ratio = float(w["steerRatio"].iloc[0]) if "steerRatio" in w and w["steerRatio"].iloc[0] > 0 else None
    t = w["timestamp"].to_numpy()
    if "calibrationPhase" in w:
        phase = w["calibrationPhase"].to_numpy()
    else:                                             # old recordings, poses searched in the signal
        phase = find_calibration(t, w[["gyroX", "gyroY", "gyroZ"]].to_numpy(),
                                 w[["gravityX", "gravityY", "gravityZ"]].to_numpy())
    if not (phase > 0).any():
        return w, np.nan, ratio
    # driving starts after the last pose
    drive = (phase == 0) & (t > t[phase > 0].max())
    cal = phase > 0
    # the wrist axis comes from driving, not from the poses
    axis = wrist_axis(t[drive], w.loc[drive, ["gyroX", "gyroY", "gyroZ"]].to_numpy())
    gain = calibration_gain(t[cal], w.loc[cal, ["gravityX", "gravityY", "gravityZ"]].to_numpy(), phase[cal], axis)
    return w[drive].reset_index(drop=True), gain, ratio


def clock_offset(t_watch, rate_watch, t_acc, steer_acc):
    """Offset between the Watch and PC clocks, in seconds to add to the ACC timestamps.

    It is the lag, within SYNC_MAX_LAG, that maximizes the correlation between the Watch
    steering rate and the derivative of the ACC steering.
    """
    L = C.SYNC_MAX_LAG
    grid = np.arange(max(t_watch[0], t_acc[0]), min(t_watch[-1], t_acc[-1]), 1 / C.FS)
    w = np.interp(grid, t_watch, rate_watch)
    # the derivative amplifies noise, so filter first
    a = np.gradient(lowpass(np.interp(grid, t_acc, steer_acc), 5.0), 1 / C.FS)
    w, a = (w - w.mean()) / w.std(), (a - a.mean()) / a.std()
    n = int(L * C.FS)
    core = slice(n, len(grid) - n)
    scores = [np.mean(w[core] * a[n + lag:len(grid) - n + lag]) for lag in range(-n, n + 1)]
    best = int(np.argmax(np.abs(scores))) - n
    return -best / C.FS


def _read(path, columns):
    """Reads the given columns, converts true/false to 1/0, sorts by time and drops duplicate timestamps."""
    df = pd.read_csv(path, usecols=columns, low_memory=False)
    for c in df.columns:
        if df[c].dtype == object:
            text = df[c].astype(str).str.strip().str.lower()
            df[c] = text.map({"true": 1.0, "false": 0.0}) if text.isin(["true", "false"]).mean() > 0.9 \
                else pd.to_numeric(df[c], errors="coerce")
    return df.dropna().sort_values("timestamp").drop_duplicates("timestamp").astype(float)
