"""Corner passes, Watch measures and estimates of understeer and oversteer."""

import numpy as np
import pandas as pd

from . import config as C
from .steering import lowpass

PHENOMENA = ["understeer", "oversteer"]


def corner_passes(session, template, times, u):
    """One pass for every corner of the template in every localized lap.

    Args:
        times, u: position in the lap estimated from the Watch.

    Returns:
        DataFrame with the start and end indices of the corner, the mean steering at mid-corner and
        the steering profile, positive towards the inside of the corner
    """
    ok = np.isfinite(u)
    tt, uu = times[ok], u[ok]
    if len(uu) < 2:
        return pd.DataFrame()
    steer = np.degrees(lowpass(session.angle, C.CORNER_HZ))
    seconds_per_lap = (tt[-1] - tt[0]) / max(uu[-1] - uu[0], 1e-9)
    margin = int(C.CORNER_MARGIN * C.FS)

    rows = []
    for corner in template["corners"]:
        for lap in range(int(uu[0]), int(uu[-1]) + 1):
            u0, u1 = lap + corner["start"], lap + corner["end"]
            if u0 < uu[0] or u1 > uu[-1]:
                continue
            k0, k1 = np.searchsorted(uu, [u0, u1])
            if k0 == 0 or tt[k1] - tt[k0 - 1] > (u1 - u0) * seconds_per_lap + C.MAX_GAP:
                continue                                  # corner inside a localization gap
            a, b = (int((np.interp(x, uu, tt) - session.t[0]) * C.FS) for x in (u0, u1))
            if b - a < 0.6 * C.FS or a < 0 or b > len(session.t):
                continue
            # towards the inside is always positive, so right and left can be compared
            direction = np.sign(steer[a:b].mean()) or 1.0
            mid = slice(a + int((b - a) * C.MIDDLE[0]), a + int((b - a) * C.MIDDLE[1]))
            steer_mid = direction * steer[mid].mean()
            lo, hi = max(0, a - margin), min(len(steer), b + margin)
            points = np.linspace(lo, hi - 1, C.PROFILE_POINTS)
            profile = direction * np.interp(points, np.arange(lo, hi), steer[lo:hi])
            rows.append(dict(
                session=session.name, circuit=session.circuit, corner=corner["id"], sector=corner["sector"],
                lap=lap, a=a, b=b, steer_mid=steer_mid, profile=profile,
            ))
    return pd.DataFrame(rows)


def watch_measures(passes, corners):
    """Adds less_steering, how much less than the typical profile of the corner you steer at the worst point."""
    less = [(corners[c]["reference"] - p).max() if c in corners else np.nan
            for c, p in zip(passes.corner, passes.profile)]
    return passes.assign(less_steering=less)


# Watch measure and corner term of each phenomenon
MEASURE = {"understeer": "steer_mid", "oversteer": "less_steering"}
OFFSET = {"understeer": "understeer_offset", "oversteer": "oversteer_offset"}


def estimate(passes, corners, slope):
    """Estimates the degrees of understeer and oversteer and the score of each pass.

    estimated degrees = corner term + slope × Watch measure. Oversteer doesn't go below 0.
    """
    est = {}
    for name in PHENOMENA:
        offset = passes.corner.map(lambda c: corners[c][OFFSET[name]] if c in corners else np.nan).to_numpy()
        est[name] = offset + slope[name] * passes[MEASURE[name]].to_numpy()
    p = passes.assign(us_est=est["understeer"], os_est=np.maximum(est["oversteer"], 0))
    return p.assign(score=pass_score(p.us_est.to_numpy(), p.os_est.to_numpy()))


def severity(understeer, oversteer, k=1.0):
    """Degrees beyond the zone that costs nothing, divided by the scale.

    k multiplies zone and scale, only used for the sensitivity analysis.
    """
    su = np.maximum(understeer - C.UNDERSTEER_DEADZONE * k, 0) / (C.UNDERSTEER_SCALE * k)
    so = np.maximum(oversteer - C.OVERSTEER_DEADZONE * k, 0) / (C.OVERSTEER_SCALE * k)
    return su, so


def pass_score(understeer, oversteer, k=1.0):
    """Value of the corner between 0 and 1, exp(-(su² + so²))."""
    su, so = severity(understeer, oversteer, k)
    return np.exp(-(su ** 2 + so ** 2))


def lap_scores(passes, column="score"):
    """Score of each lap, average of the corner values from 0 to 100."""
    return (100 * passes[column]).groupby([passes.session, passes.lap]).mean().rename("score")
