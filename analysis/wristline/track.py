"""Track template and localization in the lap using only the Watch."""

import numpy as np

from . import config as C
from .steering import lowpass, slow_steering


def build_template(sessions):
    """Template of a track from the training set sessions.

    The typical steering comes from the Watch, because that is the signal the app will have.
    Corners and sectors come from the ACC steering instead, which is cleaner.
    """
    durations = [len(lap) / C.FS for s in sessions for lap in acc_laps(s)]
    lap_seconds = float(np.median(durations))
    n = int(round(lap_seconds / C.TEMPLATE_RESOLUTION))
    phase = np.linspace(0, 1, n, endpoint=False)
    watch, acc, position, sector = [], [], [], []
    for s in sessions:
        w = slow_steering(s.angle)
        a = lowpass(s.acc["steerAngle"], C.SLOW_HZ)
        for lap in acc_laps(s):
            k = lap[0] + (phase * len(lap)).astype(int)
            watch.append(w[k])
            acc.append(a[k])
            position.append(s.acc["normalizedCarPosition"][k])
            sector.append(s.acc["currentSectorIndex"][k])
    steer = np.median(acc, axis=0)
    scale = np.percentile(np.abs(steer), 95)
    sector = np.median(sector, axis=0)                   # ACC sectors 0, 1, 2
    segments = _merge(steer, _above(steer, C.CORNER_ON * scale, C.CORNER_OFF * scale),
                      int(C.CORNER_GAP / (lap_seconds / n)))
    corners = [dict(id=i + 1, start=a / n, end=b / n, sector=int(sector[(a + b) // 2]) + 1)
               for i, (a, b) in enumerate(segments)]
    return dict(steering=np.median(watch, axis=0), lap_seconds=lap_seconds,
                corners=corners, position=np.median(position, axis=0))


def acc_laps(s):
    """Indices of the full laps outside the pits, according to ACC."""
    lap, pit, pos = s.acc["completedLaps"], s.acc["pit"], s.acc["normalizedCarPosition"]
    laps = []
    for n in np.unique(lap):
        k = np.where((lap == n) & ~pit)[0]
        # skip the out lap, laps under 60 s and laps that don't cover the whole track
        if n >= 1 and len(k) >= 60 * C.FS and np.ptp(pos[k]) > 0.95:
            laps.append(k)
    return laps


def _above(x, on, off):
    """Stretches where |x| goes above on and stays above off, with hysteresis."""
    out, i = [], 0
    while i < len(x):
        if abs(x[i]) < on:
            i += 1
            continue
        sign = np.sign(x[i])
        a = b = i
        while a > 0 and x[a - 1] * sign > off:
            a -= 1
        while b < len(x) - 1 and x[b + 1] * sign > off:
            b += 1
        out.append((a, b + 1))
        i = b + 1
    return out


def _merge(x, segments, gap):
    """Merges stretches in the same direction separated by less than gap points.

    Chicanes change direction and stay separate corners.
    """
    out = []
    for a, b in segments:
        if out and a - out[-1][1] < gap and np.sign(x[a:b].mean()) == np.sign(x[out[-1][0]:out[-1][1]].mean()):
            out[-1] = (out[-1][0], b)
        else:
            out.append((a, b))
    return out


def localize(t, angle, template):
    """Position in the lap u(t) = completed laps + phase, estimated every STEP seconds.

    Returns:
        (times, u), with u NaN where the stretch isn't recognized
    """
    steer = slow_steering(angle)
    lap_seconds = lap_duration(steer, template["lap_seconds"])
    times, phase, similarity = match_template(t, steer, template, lap_seconds)
    return times, follow(times, phase, similarity, lap_seconds)


def lap_duration(steer, typical):
    """Lap duration in the session, from the autocorrelation peak of the steering."""
    x = np.abs(steer[::int(C.FS / C.LOC_FS)])  # absolute value, so right and left weigh the same
    x = x - x.mean()
    ac = np.correlate(x, x, "full")[len(x) - 1:]
    ac /= ac[0]
    lo = int(C.LAP_SEARCH[0] * typical * C.LOC_FS)
    hi = min(int(C.LAP_SEARCH[1] * typical * C.LOC_FS), len(ac) - 1)
    k = lo + int(np.argmax(ac[lo:hi]))  # bounded, or it could pick two laps
    return k / C.LOC_FS


def match_template(t, steer, template, lap_seconds):
    """Every STEP seconds, compares a window of steering with the template.

    The window covers CONTEXT seconds before and after. The estimated phase is the one with
    the highest normalized correlation.

    Returns:
        (times, phase, correlation)
    """
    x = steer[::int(C.FS / C.LOC_FS)]
    n = int(lap_seconds * C.LOC_FS)
    N = len(template["steering"])
    ref = np.interp(np.arange(n) / n, np.arange(N) / N, template["steering"], period=1)
    half = int(C.CONTEXT * C.LOC_FS)
    m = 2 * half
    ring = np.r_[ref, ref[:m]]                           # the lap is cyclic
    # cumulative sums give the standard deviation of every window at once
    s1, s2 = np.cumsum(np.r_[0, ring]), np.cumsum(np.r_[0, ring ** 2])
    mean = ((s1[m:] - s1[:-m]) / m)[:n]
    std = np.sqrt(np.maximum(((s2[m:] - s2[:-m]) / m)[:n] - mean ** 2, 1e-12))

    times, phase, similarity = [], [], []
    for c in range(half, len(x) - half, int(C.STEP * C.LOC_FS)):
        seg = x[c - half:c + half]
        seg = (seg - seg.mean()) / (seg.std() + 1e-9)
        r = np.correlate(ring, seg, "valid")[:n] / (m * std)
        k = int(np.argmax(r))
        times.append(t[0] + c / C.LOC_FS)
        phase.append(((k + half) / n) % 1.0)  # phase at the center of the window
        similarity.append(r[k])
    return np.array(times), np.array(phase), np.array(similarity)


def follow(times, phase, similarity, lap_seconds):
    """Turns the isolated phase estimates into a continuous position u(t).

    Keeps the runs of consistent estimates at least MIN_RUN long and, between one run and the next,
    picks the number of laps compatible with the elapsed time. After a crash you lose time,
    you don't gain it, so a run that jumps too far ahead or goes back is dropped.
    """
    runs, run = [], []
    for k in range(len(times)):
        ok = similarity[k] >= C.MIN_SIMILARITY
        dt = times[k] - times[run[-1]] if run else 0.0
        continues = run and dt <= 2 * C.STEP and _plausible(_step(phase[k] - phase[run[-1]]), dt, lap_seconds)
        if ok and continues:
            run.append(k)
            continue
        if run:
            runs.append(run)
        run = [k] if ok else []
    if run:
        runs.append(run)

    u = np.full(len(times), np.nan)
    last = None
    for run in runs:
        if times[run[-1]] - times[run[0]] < C.MIN_RUN:
            continue
        pos = phase[run[0]] + np.r_[0, np.cumsum(_step(np.diff(phase[run])))]
        if last is not None:
            # the phase alone doesn't say how many laps went by, the elapsed time does
            elapsed = times[run[0]] - last[0]
            expected = last[1] + elapsed / lap_seconds
            reach = last[1] + (elapsed * (1 + C.MAX_PACE) + C.LOC_TOLERANCE) / lap_seconds
            behind = last[1] - C.LOC_TOLERANCE / lap_seconds  # back only because of noise
            laps = np.arange(np.ceil(behind - pos[0]), np.floor(reach - pos[0]) + 1)
            if len(laps) == 0:                  # wrong match
                continue
            pos += laps[np.argmin(np.abs(laps + pos[0] - expected))]
        u[run] = pos
        last = (times[run[-1]], pos[-1])
    return u


def _step(d):
    """Signed phase difference, between -0.5 and 0.5."""
    return -((-np.asarray(d) + 0.5) % 1.0 - 0.5)


def _plausible(advance, dt, lap_seconds):
    """True if between two estimates the position moves at most at full pace and doesn't go back, apart from noise."""
    tol = C.LOC_TOLERANCE / lap_seconds
    return -tol <= advance <= (dt * (1 + C.MAX_PACE)) / lap_seconds + tol
