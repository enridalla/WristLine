# Contributing

Thanks for your interest. [Write to me on LinkedIn](https://www.linkedin.com/in/enrico-dalla-stella) before starting something big, so we can agree on it first.

## What would help most

1. **Sessions from other drivers.** I drove all the current ones. More sessions from me don't improve the model, a different driver could.
2. **An export for the recordings.** The app deletes a recording once it has been analyzed, and its timestamps count from when the Watch was turned on. To train on them it needs a way to save the CSV with Unix timestamps. For now I collect the training data with [separate tools](#send-me-your-sessions).
3. **New tracks.** Corner analysis only works on Monza, Nürburgring GP and Red Bull Ring.
4. **More tests.** The analysis is covered, the communication between Watch and iPhone is not.

## Send me your sessions

You don't need to train anything. Send me your Watch and ACC recordings and I will add them to mine, retrain the model and update the app for everyone.

WristLine can't export recordings yet, so you need the two tools I use, a recorder for the Watch and one for the ACC telemetry on the PC. They are not in this repository. [Write to me on LinkedIn](https://www.linkedin.com/in/enrico-dalla-stella) and we will work out together how to set them up.

1. Record the Watch and the ACC telemetry of the same session with those tools. If you already have your own, the files must follow the [format below](#recording-format). A few sessions on the same track are more useful than one on each.
2. Remove the `heartRate` column from the Watch file.
3. Send me a link to download the files.
4. Tell me the track, the car, the steering ratio of the setup, which wrist you wear the Watch on and whether the sessions are all yours.

I use the recordings only to train and evaluate the model, and I don't publish them. When there are enough sessions I keep some out of the training, to check how the model does on drivers it has never seen.

## Recording format

Every session is a pair of CSV files with the same name.

```text
analysis/data/Watch/<track>_<n>_watch.csv
analysis/data/ACC/<track>_<n>_acc.csv
```

`analysis/data_test/` has the same structure and is used only for the final evaluation.

| File | Columns |
| --- | --- |
| Watch | `timestamp`, `gyroX/Y/Z` (rad/s), `gravityX/Y/Z` (g), `attRoll` (rad) |
| Watch, optional | `calibrationPhase` (0 driving, 1 straight, 2 right, 3 left), `steerRatio` |
| ACC | `timestamp`, `packetId`, `steerAngle`, `speedKmh`, `normalizedCarPosition`, `completedLaps`, `currentSectorIndex`, `isInPitLane`, `accG_x`, `tyreSlipAngle_FL/FR/RL/RR` (rad) |

- Timestamps are Unix seconds in both files. The two clocks can differ by up to 8 seconds, the pipeline aligns them.
- The Watch should record at about 100 Hz.
- The out lap doesn't count. The other laps must be complete, outside the pits and at least 60 seconds long.

## Retrain the model yourself

This is useful to try changes to the pipeline, or to get a model made only for you.

```bash
cd analysis
pip install -r requirements.txt
python main.py
```

It validates on the sessions in `data/`, trains on all of them and then evaluates on `data_test/`, if it exists. The reports go to `analysis/output/`.

- You need at least two sessions for each track, because the validation leaves one out.
- Tracks in `data_test/` must also be in `data/`.
- The script overwrites `app/WristLine/Resources/wristline_model.json`. Build the app again to use the new model.
- My recordings are not in the repository, so the new model only knows the sessions you give it. To have them combined with mine, [send them to me](#send-me-your-sessions).

## Add a track

1. Use the track key as `<track>` in the file names. It is the `modelKey` in [`ACCContent.swift`](app/WristLine/Models/ACCContent.swift), or the `id` if there is no `modelKey`, for example `spa`.
2. Record a few sessions and run the pipeline. The app enables the corner analysis for every track it finds in the model.
3. To color the corners on the map, the outline in [`track_maps.json`](app/WristLine/Resources/track_maps.json) must start at the finish line and follow the lap position, with `aligned` set to `true`.

## Run the tests

```bash
swift test                                   # analysis in Swift, from the root of the repository
pip install -r analysis/requirements-dev.txt
pytest analysis                              # pipeline in Python
```

The two pipelines must give the same numbers. If you change the model or the signal processing, change both and then update the values they share.

```bash
python analysis/tests/synthetic.py
```

## Pull requests with a new model

Include the `report.md` files for validation and test set, and say how many drivers, sessions and tracks you used. Precision and recall matter as much as the lap score.

## Privacy

The recordings contain how your wrist moves and, if you leave the column in, your heart rate. The pipeline doesn't use it, so remove it before sharing.
