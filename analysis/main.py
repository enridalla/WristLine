"""Full WristLine pipeline.

Run it with python main.py. In order, it does
1. leave-one-session-out validation on the training set (data/)
2. training of the final model on the whole training set, also copied to the app
3. evaluation on the test set (data_test/) with the saved model

Each folder contains Watch/<track>_<n>_watch.csv and ACC/<track>_<n>_acc.csv.
"""

import shutil
from pathlib import Path

import pandas as pd

from wristline import data, evaluation, model, report

ROOT = Path(__file__).resolve().parent
DATA, TEST, OUTPUT = ROOT / "data", ROOT / "data_test", ROOT / "output"
MODEL_FILE = OUTPUT / "wristline_model.json"
APP_MODEL = ROOT.parent / "app" / "WristLine" / "Resources" / "wristline_model.json"


def validate(sessions):
    print(f"Leave-one-session-out validation on {len(sessions)} sessions...")
    passes = evaluation.loso(sessions)
    results = evaluation.evaluate(passes, sessions)
    report.write_report(results, passes, OUTPUT)
    print(f"Report in {OUTPUT / 'report.md'}")


def train(sessions, default_gain):
    m = model.fit(sessions)
    model.save(m, MODEL_FILE, default_gain)
    shutil.copy(MODEL_FILE, APP_MODEL)
    for name in ("understeer", "oversteer"):
        print(f"{name}: slope {m['slope'][name]:.3f}")
    print(f"wrist gain for sessions without calibration: {default_gain:.3f}")
    print(f"Model in {MODEL_FILE}, copied to {APP_MODEL}")


def test():
    m, saved = model.load(MODEL_FILE)
    sessions, _ = data.load_all(TEST, default_gain=saved["default_gain"])
    print(f"Test set, {len(sessions)} sessions...")
    passes = pd.concat([evaluation.label(model.analyze(s, m), s, m) for s in sessions], ignore_index=True)
    results = evaluation.evaluate(passes, sessions)
    out = OUTPUT / "test_set"
    out.mkdir(parents=True, exist_ok=True)
    report.write_report(results, passes, out, confirmation=True)
    print(f"Report in {out / 'report.md'}")


if __name__ == "__main__":
    OUTPUT.mkdir(exist_ok=True)
    sessions, default_gain = data.load_all(DATA)
    validate(sessions)
    train(sessions, default_gain)
    if TEST.exists():
        test()
    else:
        print("No data_test folder, skipping the test set.")
