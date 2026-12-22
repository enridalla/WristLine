"""Leave-one-session-out validation and metrics, always against the ACC ground truth."""

import numpy as np
import pandas as pd
from scipy.stats import pearsonr, spearmanr

from . import config as C
from .corners import PHENOMENA, lap_scores, pass_score, severity
from .model import analyze, fit
from .track import acc_laps
from .truth import TRUTH, add_truth, grip_curve

NAME = {"understeer": "understeer", "oversteer": "oversteer"}
ESTIMATE = {"understeer": "us_est", "oversteer": "os_est"}
MEASURE = {"understeer": "steer_mid", "oversteer": "less_steering"}
SENSITIVITY = (0.5, 0.75, 1.0, 1.5, 2.0)


def loso(sessions):
    """Leave-one-session-out validation, each session is analyzed with a model trained on the others."""
    out = []
    for s in sessions:
        train = [o for o in sessions if o.name != s.name]
        m = fit(train)
        out.append(label(analyze(s, m), s, m))
    return pd.concat(out, ignore_index=True)


def label(passes, session, model):
    """Adds ground truth, true score, corner-only estimate and localization check."""
    p = add_truth(passes, session)
    p = check_localization(p, session, model["templates"][session.circuit])
    corners = model["corners"][session.circuit]
    # baseline to beat, the training mean of the corner without looking at the Watch
    only_corner = {name: p.corner.map(lambda c, n=name: corners[c].get(f"mean_{n}", np.nan) if c in corners else np.nan)
                   for name in PHENOMENA}
    return p.assign(score_true=pass_score(p.us_deg.to_numpy(), p.os_deg.to_numpy()),
                    only_corner_understeer=only_corner["understeer"], only_corner_oversteer=only_corner["oversteer"])


def evaluate(passes, sessions):
    """Computes all the report metrics on the valid passes."""
    d = passes[passes.valid].dropna(subset=["us_est", "os_est", "us_deg", "os_deg"])
    d = d.assign(**steering_ceiling(d, sessions))
    return dict(
        sessions=len(sessions), n_passes=len(d), grip=grip_curve(sessions),
        localization=localization_report(passes, sessions),
        phenomena={NAME[m]: phenomenon_report(d, m) for m in PHENOMENA},
        negative_control={NAME[m]: negative_control(d, m) for m in PHENOMENA},
        lap_score=lap_score_report(d),
        sensitivity=sensitivity_report(d),
    )


def centered(d, column):
    """Deviation from the corner mean."""
    return d[column] - d.groupby(["circuit", "corner"])[column].transform("mean")


def within_rho(d, x, y):
    """Spearman on the deviations from the corner mean.

    Measures how much the Watch adds compared with only knowing which corner you are in.
    """
    return float(spearmanr(centered(d, x), centered(d, y)).statistic)


def phenomenon_report(d, measure):
    """Correlation, error and flagged corners for a phenomenon, with the corner-only and ACC steering references."""
    y, x = d[TRUTH[measure]].to_numpy(), d[ESTIMATE[measure]].to_numpy()
    only = d[f"only_corner_{measure}"].to_numpy()
    return dict(
        rho=float(spearmanr(x, y).statistic), mae=float(np.mean(np.abs(y - x))),
        rho_only_corner=float(spearmanr(only, y).statistic),
        rho_within_corner=within_rho(d, ESTIMATE[measure], TRUTH[measure]),
        flags=flag_report(d, measure),
        ceiling=dict(watch=within_rho(d, MEASURE[measure], TRUTH[measure]),
                     acc=within_rho(d, f"acc_{MEASURE[measure]}", TRUTH[measure])),
    )


def penalty(d, measure, column):
    """Points lost by the corner (0-1) for a single phenomenon, computed from the degrees in the column."""
    zeros = np.zeros(len(d))
    su, so = severity(d[column].to_numpy(), zeros) if measure == "understeer" else severity(zeros, d[column].to_numpy())
    return 1 - np.exp(-(su if measure == "understeer" else so) ** 2)


def level(pen):
    """Level of the corner, 0 clean, 1 slightly too much (outlined square), 2 too much (filled square)."""
    return (pen >= 1 - np.exp(-C.NOTICEABLE ** 2)).astype(int) + (pen >= 1 - np.exp(-C.TOO_MUCH ** 2))


def scores(t, e):
    """Precision, recall and F1 of the positive class, with t ground truth and e estimate."""
    tp, fp, fn = int((t & e).sum()), int((~t & e).sum()), int((t & ~e).sum())
    precision = tp / (tp + fp) if tp + fp else np.nan
    recall = tp / (tp + fn) if tp + fn else np.nan
    f1 = 2 * tp / (2 * tp + fp + fn) if tp + fp + fn else np.nan
    return dict(tp=tp, fp=fp, fn=fn, tn=int((~t & ~e).sum()), precision=precision, recall=recall, f1=f1)


def flag_report(d, measure):
    """Corners with a filled square, Watch against ground truth.

    Includes the 2x2 matrix, the 3x3 one on the three levels and the results per session.
    """
    true, est = penalty(d, measure, TRUTH[measure]), penalty(d, measure, ESTIMATE[measure])
    lt, le = level(true), level(est)
    out = scores(lt == 2, le == 2)
    out.update(r=float(pearsonr(true, est).statistic),
               matrix=[[int(((lt == i) & (le == j)).sum()) for j in range(3)] for i in range(3)],
               by_session={sess: scores(lt[m] == 2, le[m] == 2)
                           for sess in sorted(d.session.unique()) for m in [(d.session == sess).to_numpy()]})
    return out


def steering_ceiling(d, sessions):
    """The two measures computed with the ACC steering instead of the Watch.

    This is the case of a perfect steering sensor, so the limit of what the Watch can do.
    """
    by_name = {s.name: s for s in sessions}
    margin = int(C.CORNER_MARGIN * C.FS)
    mids, profiles = [], []
    for _, p in d.iterrows():
        steer = by_name[p.session].acc["steerAngle"]
        a, b = int(p.a), int(p.b)
        direction = np.sign(steer[a:b].mean()) or 1.0
        mid = slice(a + int((b - a) * C.MIDDLE[0]), a + int((b - a) * C.MIDDLE[1]))
        lo, hi = max(0, a - margin), min(len(steer), b + margin)
        mids.append(direction * steer[mid].mean())
        profiles.append(direction * np.interp(np.linspace(lo, hi - 1, C.PROFILE_POINTS), np.arange(lo, hi), steer[lo:hi]))
    profiles = pd.Series(profiles, index=d.index)
    less = pd.Series(np.nan, index=d.index)
    # typical profile taken from the other sessions, as in leave-one-session-out
    for (circuit, corner), g in d.groupby(["circuit", "corner"]):
        for session in g.session.unique():
            others = g.index[g.session != session]
            if len(others):
                ref = np.median(np.stack(profiles[others]), axis=0)
                for i in g.index[g.session == session]:
                    less[i] = (ref - profiles[i]).max()
    return {"acc_steer_mid": mids, "acc_less_steering": less.to_numpy()}


def negative_control(d, measure, repeats=200, seed=0):
    """Negative control, within-corner correlation with the ground truth shuffled across laps.

    It should be about 0.
    """
    rng = np.random.default_rng(seed)
    key = ["session", "corner"]
    est = d[ESTIMATE[measure]] - d.groupby(key)[ESTIMATE[measure]].transform("mean")
    truth = d[TRUTH[measure]] - d.groupby(key)[TRUTH[measure]].transform("mean")
    rhos = [spearmanr(est, truth.groupby([d.session, d.corner]).transform(lambda v: rng.permutation(v.to_numpy()))).statistic
            for _ in range(repeats)]
    return float(np.mean(rhos)), float(np.percentile(rhos, 2.5)), float(np.percentile(rhos, 97.5))


def lap_score_report(d):
    """Lap score from the Watch against the same score computed with the ground truth, on laps with at least 5 corners."""
    laps = pd.DataFrame({"score": lap_scores(d), "true": lap_scores(d, "score_true"),
                         "corners": d.groupby([d.session, d.lap]).size()})
    laps = laps[laps.corners >= 5]
    return dict(laps=len(laps), rho=spearmanr(laps.score, laps.true).statistic,
                mean_error=float(np.mean(np.abs(laps.score - laps.true))),
                mean_true=float(laps.true.mean()), mean_score=float(laps.score.mean()), points=laps)


def sensitivity_report(d):
    """Recomputes the score with zones and scales multiplied by k, to see how much the thresholds matter."""
    def laps(scale, us, os_):
        v = pd.Series(pass_score(d[us].to_numpy(), d[os_].to_numpy(), scale), index=d.index)
        out = (100 * v).groupby([d.session, d.lap]).agg(["mean", "size"])
        return out[out["size"] >= 5]["mean"]
    nominal = laps(1.0, "us_deg", "os_deg")
    rows = []
    for k in SENSITIVITY:
        true, est = laps(k, "us_deg", "os_deg"), laps(k, "us_est", "os_est")
        rows.append((k, float(spearmanr(true, nominal).statistic), float(spearmanr(est, true).statistic),
                     float(true.mean())))
    return rows


def check_localization(passes, session, template):
    """Checks with ACC that every pass is in the right corner.

    A pass is right if halfway through it, according to normalizedCarPosition, the car was inside that corner.
    """
    pos = session.acc["normalizedCarPosition"]
    corners = {c["id"]: c for c in template["corners"]}
    phase = np.arange(len(template["position"])) / len(template["position"])
    full_laps = np.zeros(len(pos), bool)
    for lap in acc_laps(session):
        full_laps[lap] = True
    right, on_full_lap = [], []
    for _, p in passes.iterrows():
        c = corners[p.corner]
        start, end = np.interp([c["start"], c["end"]], phase, template["position"])
        k = (int(p.a) + int(p.b)) // 2
        inside = start <= pos[k] <= end if start <= end else (pos[k] >= start or pos[k] <= end)
        right.append(inside)
        on_full_lap.append(full_laps[k])
    return passes.assign(right_corner=right, on_full_lap=on_full_lap)


def localization_report(passes, sessions):
    """Localization precision and recall against the true passes (full ACC laps × corners)."""
    expected = sum(len(acc_laps(s)) * passes[passes.session == s.name].corner.nunique() for s in sessions)
    right = passes.right_corner
    return dict(expected=expected, found=len(passes), right=int(right.sum()), precision=right.mean(),
                recall=(right & passes.on_full_lap).sum() / expected)
