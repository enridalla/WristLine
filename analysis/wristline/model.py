"""Model training, analysis of a session and export of the JSON for the app."""

import json
from pathlib import Path

import numpy as np
import pandas as pd

from . import config as C
from .corners import MEASURE, OFFSET, PHENOMENA, corner_passes, estimate, watch_measures
from .track import build_template, localize
from .truth import TRUTH, add_truth


def fit(sessions):
    """Trains the model on the training set.

    Computes the template of each track and the reference profile of each corner, then fits the regression.
    """
    circuits = sorted({s.circuit for s in sessions})
    model = dict(templates={c: build_template([s for s in sessions if s.circuit == c]) for c in circuits})
    passes = pd.concat([add_truth(raw_passes(s, model), s) for s in sessions], ignore_index=True)
    passes = passes[passes.valid]
    model["corners"] = {c: {k: dict(reference=np.median(np.stack(g.profile), axis=0))
                            for k, g in passes[passes.circuit == c].groupby("corner")}
                        for c in circuits}
    passes = pd.concat([watch_measures(g, model["corners"][c]) for c, g in passes.groupby("circuit")])
    model["slope"] = {}
    for name in PHENOMENA:
        slope, offsets = fit_geometry(passes, MEASURE[name], TRUTH[name])
        model["slope"][name] = slope
        for (c, k), v in offsets.items():
            model["corners"][c][k][OFFSET[name]] = v
        for (c, k), v in passes.groupby(["circuit", "corner"])[TRUTH[name]].mean().items():
            model["corners"][c][k][f"mean_{name}"] = float(v)  # baseline of the report
    return model


def raw_passes(session, model):
    """Localizes the session on the track template and cuts out the corner passes."""
    template = model["templates"][session.circuit]
    times, u = localize(session.t, session.angle, template)
    return corner_passes(session, template, times, u)


def analyze(session, model):
    """Analysis using only the Watch."""
    passes = raw_passes(session, model)
    if passes.empty:
        return passes
    corners = model["corners"][session.circuit]
    return estimate(watch_measures(passes, corners), corners, model["slope"])


def fit_geometry(passes, measure, truth):
    """Regression ground truth = corner term + b × measure.

    b is shared by all corners and is fitted on the deviations from the mean of each corner,
    so the differences in geometry between corners don't affect it.

    Returns:
        (b, term of each corner)
    """
    key = [passes.circuit, passes.corner]
    x = passes[measure] - passes.groupby(key)[measure].transform("mean")
    y = passes[truth] - passes.groupby(key)[truth].transform("mean")
    b = float(np.sum(x * y) / np.sum(x * x))
    offsets = (passes[truth] - b * passes[measure]).groupby(key).mean()
    return b, {k: float(v) for k, v in offsets.items()}


def save(model, path, default_gain):
    """Saves the model in the JSON the app reads."""
    def corner(c, params):
        out = {k: round(v, 5) if isinstance(v, float) else v for k, v in c.items()}
        p = params.get(c["id"])
        # a corner without valid passes in training has no terms, the app doesn't score it
        if p is not None and OFFSET["oversteer"] in p:
            out.update(understeer_offset=round(p[OFFSET["understeer"]], 5),
                       oversteer_offset=round(p[OFFSET["oversteer"]], 5),
                       reference=[round(float(v), 4) for v in p["reference"]])
        return out

    out = dict(
        config={k.lower(): v for k, v in vars(C).items() if k.isupper()},
        slope=model["slope"],
        default_gain=round(default_gain, 4),
        circuits={name: dict(lap_seconds=round(t["lap_seconds"], 3),
                             steering=[round(float(v), 5) for v in t["steering"]],
                             position=[round(float(v), 5) for v in t["position"]],
                             corners=[corner(c, model["corners"][name]) for c in t["corners"]])
                  for name, t in model["templates"].items()},
    )
    Path(path).write_text(json.dumps(out, indent=1))


def load(path):
    """Reads the model JSON.

    Returns:
        (model in the format returned by fit, content of the file)
    """
    m = json.loads(Path(path).read_text())
    templates = {name: dict(t, steering=np.array(t["steering"]), position=np.array(t["position"]))
                 for name, t in m["circuits"].items()}
    corners = {name: {c["id"]: dict(reference=np.array(c["reference"]),
                                    understeer_offset=c["understeer_offset"],
                                    oversteer_offset=c["oversteer_offset"])
                      for c in t["corners"] if "reference" in c}
               for name, t in m["circuits"].items()}
    return dict(templates=templates, corners=corners, slope=m["slope"]), m
