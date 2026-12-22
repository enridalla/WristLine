"""A made-up drive with a known answer, and the values the Swift app must reproduce on it.

Run this file to regenerate the fixture after changing the model or the signal processing:

    python analysis/tests/synthetic.py
"""

import json
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "analysis"))

from wristline import model  # noqa: E402
from wristline.data import Session  # noqa: E402
from wristline.steering import lowpass, steering_signals  # noqa: E402

MODEL = ROOT / "app" / "WristLine" / "Resources" / "wristline_model.json"
FIXTURE = ROOT / "Tests" / "WristLineCoreTests" / "Fixtures" / "parity.json"

# keep in sync with SyntheticDrive.swift
TRACK = "monza"
SENSOR_HZ = 100
START_PHASE = 0.5
LAPS = 4.2
AMPLITUDE = np.radians(90)
SLIDE_CORNER, SLIDE_LAP = 3, 2
SLIDE_DEPTH, SLIDE_WIDTH = np.radians(80), 0.25   # rad, s


@dataclass
class Drive:
    t: np.ndarray
    wheel: np.ndarray      # true steering wheel angle, rad
    position: np.ndarray   # true laps completed + lap fraction
    gyro: np.ndarray
    gravity: np.ndarray
    roll: np.ndarray

    def session(self):
        t, rate, angle = steering_signals(self.t, self.gyro, self.gravity, self.roll)
        return Session("synthetic", TRACK, t, rate, angle)


def load_model():
    return model.load(MODEL)[0]


def drive(trained):
    """Laps that follow the typical steering of the track, with one sudden countersteer."""
    template = trained["templates"][TRACK]
    lap = template["lap_seconds"]
    t = np.arange(int(LAPS * lap * SENSOR_HZ)) / SENSOR_HZ
    position = START_PHASE + t / lap
    bins = len(template["steering"])
    wheel = AMPLITUDE * np.interp(position % 1, np.arange(bins) / bins, template["steering"], period=1)

    corner = next(c for c in template["corners"] if c["id"] == SLIDE_CORNER)
    middle = SLIDE_LAP + (corner["start"] + corner["end"]) / 2
    slide = SLIDE_DEPTH * np.exp(-0.5 * (((position - middle) * lap) / SLIDE_WIDTH) ** 2)
    k = int((middle - START_PHASE) * lap * SENSOR_HZ)
    wheel = wheel - np.sign(wheel[k]) * slide

    # the wrist turns around x, on a tilted steering column
    gravity = np.c_[np.full(len(t), -0.3), 0.954 * np.sin(wheel), -0.954 * np.cos(wheel)]
    gyro = np.c_[np.gradient(wheel, t), np.zeros(len(t)), np.zeros(len(t))]
    return Drive(t, wheel, position, gyro, gravity, roll=wheel)


def expected():
    trained = load_model()
    passes = model.analyze(drive(trained).session(), trained).sort_values("a")
    signal = np.sin(np.arange(60) * 0.7) + 0.1 * np.arange(60)
    return dict(
        signal=dict(
            input=signal.tolist(),
            lowpass=lowpass(signal, 5.0).tolist(),
            percentile95=float(np.percentile(signal, 95)),
            correlation=np.correlate(signal, signal[10:30], "valid").tolist(),
            interpolated=np.interp([-1.0, 0.5, 7.25, 80.0], np.arange(60), signal).tolist(),
        ),
        passes=[dict(lap=int(p.lap) + 1, corner=int(p.corner),
                     understeer=round(p.us_est, 4), oversteer=round(p.os_est, 4), score=round(p.score, 4))
                for p in passes.itertuples()],
    )


if __name__ == "__main__":
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(json.dumps(expected(), indent=1) + "\n")
    print(f"Written {FIXTURE.relative_to(ROOT)}")
