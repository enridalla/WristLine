<p align="center">
  <img src="app/WristLine/Assets.xcassets/AppIcon.appiconset/WristLine-AppIcon.png" width="104" alt="WristLine app icon">
</p>

<h1 align="center">WristLine</h1>

<p align="center">
  Finds understeer and oversteer in sim racing, corner by corner,<br>
  using only the Apple Watch on your wrist.
</p>

<p align="center">
  <a href="https://github.com/enridalla/WristLine/actions/workflows/ci.yml"><img src="https://github.com/enridalla/WristLine/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <img src="https://img.shields.io/badge/iOS%20%7C%20watchOS-26%2B-black?logo=apple" alt="iOS and watchOS 26+">
  <img src="https://img.shields.io/badge/SwiftUI-Swift%20Charts-F05138?logo=swift&logoColor=white" alt="SwiftUI and Swift Charts">
  <img src="https://img.shields.io/badge/model-Python-3776AB?logo=python&logoColor=white" alt="Model trained in Python">
  <img src="https://img.shields.io/badge/app%20dependencies-none-brightgreen" alt="No third-party dependencies in the app">
</p>

<p align="center">
  <img src="docs/screenshots/session.png" width="24%" alt="Session screen with score, track map and lap by lap grid">
  <img src="docs/screenshots/corner.png" width="24%" alt="Corner screen with the steering trace of a lap compared with the best one">
  <img src="docs/screenshots/trend.gif" width="24%" alt="Animated progress screen of a track">
  <img src="docs/screenshots/home.png" width="24%" alt="Home screen with the list of sessions">
</p>

<p align="center">
  <sub>iOS Simulator, showing real sessions I recorded with the Watch.</sub>
</p>

When a car understeers you turn the wheel more than usual. When it oversteers you quickly take steering off to catch the rear. Both movements go through your wrist, so a Watch can see them.

You start a recording, drive in Assetto Corsa Competizione, and at the end the iPhone tells you in which corners and on which laps you lost the balance of the car. While you drive, the app gets no data from the game.

I built it for the Development of Applications for Mobile Devices course at the University of Milan.

## What the app does

- Records wrist motion on the Watch at 100 Hz, plus heart rate, after a short guided calibration with the wheel.
- Works out by itself which lap and which corner you were in.
- Gives a score from 0 to 100 to every corner, lap, sector and session.
- Compares the steering of each lap with your best pass through the same corner.
- Follows your progress on each track, session after session.

## How it works

```mermaid
flowchart LR
    subgraph Watch
        A[Core Motion<br>100 Hz] --> B[CSV file]
    end
    subgraph iPhone
        C[Steering angle] --> D[Lap and corner]
        D --> E[Linear model]
        E --> F[Score]
    end
    subgraph Python[Python, training only]
        G[Watch recordings<br>and ACC telemetry] --> H[Regression]
    end
    B -->|WatchConnectivity| C
    H -->|JSON| E
```

**From wrist to steering wheel.** PCA on the gyroscope finds the axis the wrist turns around, however the Watch is worn. The angle comes from how gravity rotates around that axis, so it doesn't drift like an integrated gyroscope would. The calibration turns wrist degrees into wheel degrees.

**Position on track without GPS.** Every track has its own steering pattern. The app compares windows of steering with a typical lap and takes the best match, then joins the matches into a continuous position. After a crash it can't jump ahead faster than full pace.

**Understeer and oversteer.** The model is a line, `degrees = corner term + slope × Watch measure`. For understeer the measure is the steering at mid-corner, for oversteer it is how much less than usual you steer at the worst point. The ground truth is the slip angle of the tyres in the game telemetry, used only for training and evaluation.

## Results

The model was trained on 15 sessions on three tracks and tested on 6 sessions recorded later, with 637 corner passes. Everything is compared with the game telemetry.

| Test set | Precision | Recall | F1 |
| --- | ---: | ---: | ---: |
| Corners flagged for understeer | 0.62 | 0.97 | 0.76 |
| Corners flagged for oversteer | 0.76 | 0.78 | 0.77 |

- **Lap score.** The mean error is 4.0 points out of 100 on 59 laps.
- **Finding the corners.** The Watch found 96% of the true passes, with a precision of 1.00 on the ones it found.

<details>
<summary>Estimates against the telemetry</summary>
<br>

![Estimated understeer, oversteer and lap score against the values from the game telemetry](docs/estimates.png)

</details>

## Design decisions

**A simple model I can explain.** Earlier versions used 24 features. The final one has one slope for each phenomenon and one term for each corner. It fits in a small JSON file and runs on the phone.

**A slide is not always a mistake.** Some slip is normal at the limit, so small values cost nothing. Beyond that the score drops gradually, without a pass or fail threshold.

**Recordings don't get lost.** The Watch keeps each file until watchOS confirms the delivery. The iPhone puts it in a queue on disk, so a session survives a closed app or a phone out of range.

**Python and Swift follow the same steps.** The signal processing exists in both languages. The Swift version reproduces the behaviour of the NumPy and SciPy functions used in training, including how they treat the edges of a signal. On 6 real recordings (662 corner passes) the two gave the same estimates, and a test compares them on a synthetic drive.

## Limitations

- I drove all the sessions, with the same setup. With another driver the numbers can change.
- Corner analysis works on Monza, Nürburgring GP and Red Bull Ring. A new track needs a few sessions recorded with the telemetry.
- The Watch only sees steering. It can't notice a braking mistake, or a hand that leaves the wheel.
- The model was validated on GT3 cars only.

The next step would be sessions from other drivers.

## Contributing

Do you race in ACC with an Apple Watch? [Reach out on LinkedIn](https://www.linkedin.com/in/enrico-dalla-stella) and we will work out together how to record the Watch and the telemetry. Then I add your sessions to the training data, so the model learns from more than one driver.

[CONTRIBUTING.md](CONTRIBUTING.md) explains how it works, the recording format, and how to retrain the model yourself or add a track.

## Run it

**App.** Open `app/WristLine.xcodeproj` in Xcode 26 or newer, choose your signing team and run it on an iPhone paired with an Apple Watch. In the simulator, or without a Watch, tap **Load demo sessions** on the Home screen to explore 21 real sessions. They are already analyzed and don't include heart rate.

**Python pipeline.** It needs pairs of recordings from the Watch and from the game, in `analysis/data/Watch` and `analysis/data/ACC`. The format is described in [CONTRIBUTING.md](CONTRIBUTING.md#recording-format).

```bash
cd analysis
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python main.py   # validates, trains and exports the model to the app
```

**Tests.** They cover the signal processing, calibration, localization, score and file parsing, and don't need a simulator.

```bash
swift test
pip install -r analysis/requirements-dev.txt && pytest analysis
```

## Project structure

```text
app/
├── WristLine/          iPhone app
│   ├── Acquisition/    files and live state from the Watch
│   ├── Analysis/       signal processing, localization, model
│   ├── ViewModels/     data for each screen
│   └── Views/          SwiftUI screens, charts and animations
├── WristLineWatch/     Watch app, sensors and calibration
└── Shared/             code used by both
analysis/               training and evaluation in Python, with its tests
Tests/                  Swift tests of the analysis
Package.swift           runs them without the app
docs/                   images
```

## Privacy

Motion and heart rate go from the Watch to the iPhone and stay there. The app has no account, no analytics and no network code.

## Credits and license

The code is released under the [MIT License](LICENSE). The title font is based on Archivo, under the [SIL Open Font License](app/Shared/WristLineDisplay-OFL.txt).

Track outlines come from [f1-circuits](https://github.com/bacinger/f1-circuits) (MIT), SIMRacingApps (Apache 2.0) and © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (ODbL). They keep their own licenses.

WristLine is not affiliated with or endorsed by Kunos Simulazioni. Track, car and brand names belong to their owners.
