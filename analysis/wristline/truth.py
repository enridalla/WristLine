"""Ground truth from ACC, understeer and oversteer of each pass. Only used for training and evaluation."""

import numpy as np
import pandas as pd

from . import config as C

TRUTH = {"understeer": "us_deg", "oversteer": "os_deg"}


def axle_slip(acc):
    """Mean slip angle of the front and rear axle, in degrees."""
    front = np.degrees(0.5 * (acc["tyreSlipAngle_FL"] + acc["tyreSlipAngle_FR"]))
    rear = np.degrees(0.5 * (acc["tyreSlipAngle_RL"] + acc["tyreSlipAngle_RR"]))
    return front, rear


def add_truth(passes, session):
    """Adds the ground truth to each pass.

    us_deg is the difference between front and rear slip angle, averaged at mid-corner.
    os_deg is the peak of the rear slip angle where it exceeds both the front one and REAR_GRIP_LIMIT.
    valid excludes passes in the pits or below MIN_SPEED.
    """
    acc = session.acc
    front, rear = axle_slip(acc)
    balance = front - rear  # positive = understeer
    rear_slide = np.minimum(np.maximum(rear - front, 0), np.maximum(rear - C.REAR_GRIP_LIMIT, 0))
    margin = int(C.CORNER_MARGIN * C.FS)
    us, os_, valid = [], [], []
    for _, p in passes.iterrows():
        a, b = int(p.a), int(p.b)
        mid = slice(a + int((b - a) * C.MIDDLE[0]), a + int((b - a) * C.MIDDLE[1]))
        us.append(balance[mid].mean())
        os_.append(rear_slide[max(0, a - margin):b + margin].max())
        valid.append(not acc["pit"][a:b].any() and acc["speedKmh"][a:b].min() > C.MIN_SPEED)
    return passes.assign(us_deg=us, os_deg=os_, valid=valid)


def grip_curve(sessions, axle="rear"):
    """Median lateral acceleration per degree of slip angle.

    The grip limit is where it stops growing. In the report it is used to check REAR_GRIP_LIMIT.
    """
    rows = []
    for s in sessions:
        acc = s.acc
        ok = ~acc["pit"] & (acc["speedKmh"] > 60)
        slip = axle_slip(acc)[1 if axle == "rear" else 0][ok]
        rows.append(pd.DataFrame(dict(slip=slip, lateral_g=np.abs(acc["accG_x"][ok]))))
    d = pd.concat(rows)
    bins = pd.cut(d.slip, np.arange(0, 13, 1.0))
    curve = d.groupby(bins, observed=True).lateral_g.agg(["median", "size"])
    return [(iv.left, iv.right, float(m), int(n)) for iv, (m, n) in curve.iterrows() if n >= 100]
