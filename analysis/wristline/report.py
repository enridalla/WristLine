"""Markdown report with the main numbers and the charts as png."""

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

from . import config as C
from .corners import PHENOMENA
from .evaluation import ESTIMATE, NAME
from .truth import TRUTH

BLUE, GREY = "#1f5fa8", "grey"


def n(v):
    """Number with two decimals, "-" if undefined."""
    return "-" if np.isnan(v) else f"{v:.2f}"


def write_report(r, passes, folder, confirmation=False):
    """Writes report.md and all the charts to the folder."""
    L, ph, s = r["localization"], r["phenomena"], r["lap_score"]
    title = "test set" if confirmation else "leave-one-session-out validation on the training set"
    lines = [f"# WristLine, {title}", "", f"{r['sessions']} sessions, {r['n_passes']} corner passes.", "",
             "## Corners found by the Watch", "",
             f"precision {L['precision']:.2f}, recall {L['recall']:.2f} "
             f"({L['expected']} true passes, {L['found']} found)", "",
             "## Corners flagged by the app", "", "![](confusion.png)", "",
             "| | precision | recall | F1 | penalty correlation (r) |", "|---|---|---|---|---|"]
    for name, v in ph.items():
        f = v["flags"]
        lines.append(f"| {name} | {n(f['precision'])} | {n(f['recall'])} | {n(f['f1'])} | {n(f['r'])} |")
    lines += ["", "## Session by session", "", "![](sessions.png)", "", "## Lap score and degrees", "", "![](estimates.png)", "",
              f"Lap score on {s['laps']} laps: correlation {s['rho']:.2f}, mean error {s['mean_error']:.1f} points "
              f"(true {s['mean_true']:.0f}, Watch {s['mean_score']:.0f}).", "",
              "| | correlation | within corner | corner only, no Watch | mean error |", "|---|---|---|---|---|"]
    for name, v in ph.items():
        lines.append(f"| {name} | {n(v['rho'])} | {n(v['rho_within_corner'])} | {n(v['rho_only_corner'])} | {v['mae']:.2f} degrees |")
    lines += ["", "## Checks", "", "![](checks.png)", "",
              "## Thresholds", "", "![](thresholds.png)", ""]
    (folder / "report.md").write_text("\n".join(lines))
    plot_scatter(passes, r, folder)
    plot_matrices(r, folder)
    plot_sessions(r, folder)
    plot_checks(r, folder)
    plot_thresholds(r, folder)


def plot_scatter(passes, r, folder):
    """Estimated degrees against ground truth, and lap score."""
    d = passes[passes.valid].dropna(subset=["us_est", "os_est", "us_deg", "os_deg"])
    fig, axes = plt.subplots(1, 3, figsize=(15, 4.6))
    for ax, measure in zip(axes, PHENOMENA):
        y, x = d[TRUTH[measure]].to_numpy(), d[ESTIMATE[measure]].to_numpy()
        ax.scatter(y, x, s=6, alpha=0.35, color=BLUE, edgecolors="none")
        lo, hi = np.percentile(np.concatenate([y, x]), [0.5, 99.5])
        ax.plot([lo, hi], [lo, hi], color=GREY, ls="--", lw=1, label="perfect estimate")
        ax.set(title=f"{NAME[measure].capitalize()} (degrees)", xlabel="True (ACC)", ylabel="Estimated (Watch)",
               xlim=(lo, hi), ylim=(lo, hi))
        ax.legend(loc="upper left", fontsize=9)
        ax.grid(alpha=0.3)
    laps = r["lap_score"]["points"]
    ax = axes[2]
    ax.scatter(laps.true, laps.score, s=12, alpha=0.6, color=BLUE, edgecolors="none")
    ax.plot([0, 100], [0, 100], color=GREY, ls="--", lw=1)
    ax.set(title="Lap score", xlabel="True (ACC)", ylabel="Watch", xlim=(0, 100), ylim=(0, 100))
    ax.grid(alpha=0.3)
    save(fig, folder / "estimates.png")


def matrix(ax, m, rows, cols, title):
    """Confusion matrix with the counts, colors on a log scale."""
    m = np.array(m)
    ax.imshow(m, cmap="Blues", norm=matplotlib.colors.LogNorm(vmin=1, vmax=max(m.max(), 2)))
    for i in range(m.shape[0]):
        for j in range(m.shape[1]):
            ax.text(j, i, m[i, j], ha="center", va="center", fontsize=14,
                    color="white" if m[i, j] > m.max() / 10 else "black")
    ax.set(title=title, xticks=range(len(cols)), yticks=range(len(rows)), xticklabels=cols, yticklabels=rows)


def plot_matrices(r, folder):
    """Confusion matrices of the flagged corners, binary and with three levels."""
    fig, axes = plt.subplots(2, 2, figsize=(11, 9.5))
    for col, (name, v) in enumerate(r["phenomena"].items()):
        f = v["flags"]
        matrix(axes[0, col], [[f["tp"], f["fn"]], [f["fp"], f["tn"]]], ["ACC yes", "ACC no"], ["Watch yes", "Watch no"],
               f"{name.capitalize()} flagged\nP {n(f['precision'])}  R {n(f['recall'])}  F1 {n(f['f1'])}")
        levels = ["clean", "slight", "too much"]
        matrix(axes[1, col], f["matrix"], [f"ACC {x}" for x in levels], [f"Watch {x}" for x in levels],
               f"{name.capitalize()}, three levels")
    save(fig, folder / "confusion.png")


def plot_sessions(r, folder):
    """F1 of the flagged corners and score error, session by session."""
    ph = r["phenomena"]
    names = list(ph)
    sessions = list(next(iter(ph.values()))["flags"]["by_session"])
    laps = r["lap_score"]["points"]
    err = (laps.score - laps.true).abs().groupby(level=0).mean()
    fig, axes = plt.subplots(1, 2, figsize=(13, 4.4))
    x = np.arange(len(sessions))
    for k, n in enumerate(names):
        rows = [ph[n]["flags"]["by_session"][s] for s in sessions]
        xs = x + (k - 0.5) * 0.4
        f1 = [0 if np.isnan(row["f1"]) else row["f1"] for row in rows]
        axes[0].bar(xs, f1, 0.4, color=[BLUE, GREY][k], label=n)
        for xi, fi, row in zip(xs, f1, rows):
            label = "-" if np.isnan(row["f1"]) else str(row["tp"] + row["fn"])
            axes[0].text(xi, fi + 0.02, label, ha="center", fontsize=7)
    axes[0].set(title="F1 of the flagged corners per session\n(above the bar: corners flagged by the ground truth)",
                xticks=x, ylim=(0, 1.1))
    axes[0].set_xticklabels(sessions, rotation=60, ha="right")
    axes[0].legend()
    axes[0].grid(alpha=0.3, axis="y")
    axes[1].bar(x, [err.get(s, np.nan) for s in sessions], color=BLUE)
    axes[1].set(title="Mean lap score error per session", ylabel="points", xticks=x)
    axes[1].set_xticklabels(sessions, rotation=60, ha="right")
    axes[1].grid(alpha=0.3, axis="y")
    save(fig, folder / "sessions.png")


def plot_checks(r, folder):
    """Watch measures against the true ACC steering, and negative control."""
    ph = r["phenomena"]
    names = list(ph)
    fig, axes = plt.subplots(1, 2, figsize=(11, 4.2))
    ax, x = axes[0], np.arange(len(names))
    ax.bar(x - 0.2, [ph[n]["ceiling"]["watch"] for n in names], 0.4, color=BLUE, label="Watch")
    ax.bar(x + 0.2, [ph[n]["ceiling"]["acc"] for n in names], 0.4, color=GREY, label="true ACC steering")
    ax.set(title="Same measure, Watch against true steering", ylabel="within-corner correlation",
           xticks=x, xticklabels=names, ylim=(0, 1))
    ax.legend()
    ax.grid(alpha=0.3, axis="y")
    ax = axes[1]
    nc = r["negative_control"]
    means = [nc[n][0] for n in names]
    errs = [[nc[n][0] - nc[n][1] for n in names], [nc[n][2] - nc[n][0] for n in names]]
    ax.bar(x - 0.2, [ph[n]["rho_within_corner"] for n in names], 0.4, color=BLUE, label="ground truth")
    ax.bar(x + 0.2, means, 0.4, yerr=errs, color=GREY, label="shuffled ground truth")
    ax.axhline(0, color="black", lw=0.8)
    ax.set(title="Negative control", ylabel="within-corner correlation", xticks=x, xticklabels=names, ylim=(-0.2, 1))
    ax.legend()
    ax.grid(alpha=0.3, axis="y")
    save(fig, folder / "checks.png")


def plot_thresholds(r, folder):
    """Grip limit from the ACC data and sensitivity to the score thresholds."""
    fig, axes = plt.subplots(1, 2, figsize=(11, 4.2))
    ax = axes[0]
    grip = r["grip"]
    ax.plot([(lo + hi) / 2 for lo, hi, _, _ in grip], [m for _, _, m, _ in grip], "o-", color=BLUE)
    ax.axvline(C.REAR_GRIP_LIMIT, color="red", ls="--", lw=1, label=f"limit {C.REAR_GRIP_LIMIT:g} degrees")
    ax.set(title="Rear grip limit (ACC only)", xlabel="rear slip angle (degrees)", ylabel="lateral acceleration (g)")
    ax.legend()
    ax.grid(alpha=0.3)
    ax = axes[1]
    rows = r["sensitivity"]
    k = [row[0] for row in rows]
    ax.plot(k, [row[1] for row in rows], "o-", color=GREY, label="lap ranking against the chosen thresholds")
    ax.plot(k, [row[2] for row in rows], "o-", color=BLUE, label="Watch against ACC")
    ax.set(title="Thresholds multiplied by k", xlabel="k", ylabel="correlation", ylim=(0, 1.05))
    ax.set_xticks(k, [f"{v:g}" for v in k])
    ax.legend(fontsize=9)
    ax.grid(alpha=0.3)
    save(fig, folder / "thresholds.png")


def save(fig, path):
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)
