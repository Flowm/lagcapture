# How LagCapture measures latency

The [recording](adr/0001-recording-is-the-source-of-truth.md) is the source
of every saved measurement. Live capture, imports and both demos run through
the same analysis. See the [glossary](../GLOSSARY.md) for detector terminology
and [accuracy checks](TESTING.md#accuracy-checks) for regression limits.

## Frames and regions

Live capture prefers 720p at 240 fps. It fixes the frame duration, disables
stabilization and locks focus, exposure and white balance. The camera sends
each frame to the HEVC writer first. Only accepted frames reach the preview,
which samples up to 80 × 80 pixels per region and drops its oldest pending
sample when its eight-sample queue fills. Final analysis reads every pixel
in both regions from the saved movie.

Region rectangles use unrotated, encoded pixels. Auto-detect samples a
reduced brightness grid at up to 65 Hz for up to eight seconds. It pairs
repeated screen changes with an earlier change elsewhere. Starting at two
seconds, it checks every half second for enough evidence. Two strong paired
steps can suffice. A moving edge needs three responses and at least 75%
overlap with the patch found before the latest press. Analysis uses fixed
regions and the original frame timestamps.

PhotoKit supplies the original resource. Its capture timing remains unverified.
A slow-motion export can look like ordinary video. The time scale multiplies
elapsed time, so a known 8× slowdown uses 0.125. The nominal frame rate
determines the gap threshold.

## From motion to a measurement

1. Establish a resting image. By default the detector needs at least 400 ms
   of rest and a hold of 100 ms to 2 s. The guide cues 750 ms of rest and
   500 ms of hold. Reject holds that differ from rest by less than twice
   the input threshold or exceed the detector’s 64 MiB history budget.
2. Measure pixel distances to the resting and held images. Progress is
   `distance to rest / (distance to rest + distance to hold)`. Interpolate
   the first crossing of the [actuation point](adr/0003-input-event-at-actuation-point-via-press-protocol.md).
   The presets assume 50% travel for mechanical keys and 90% for mouse and
   gamepad buttons. The travel range shows how much this assumption matters.
3. Search from the start of travel until 500 ms after actuation or the next
   press, whichever comes first. A response needs two consecutive samples
   above threshold or one at twice the threshold. A change before actuation
   counts as early. No confirmed change counts as missed. If early and missed
   responses exceed 5% of all presses, omitting them can bias the statistics.

Each region has its own sensitivity. With optional flicker reduction, at least
16 background samples are required and 60% must agree within four luma levels.
Correction removes up to 32 levels of common brightness change without
averaging across frames or modifying the movie.

## Statistics

Given input and response brackets [I₀, I₁] and [R₀, R₁], the sampling
interval for latency is [R₀ − I₁, R₁ − I₀]. It excludes rolling shutter
and switch uncertainty. A frame gap longer than 1.5 nominal periods between
the start of travel and the response flags the measurement.

Compute min, max, mean, median, P95 (type 7) and jitter (sample standard
deviation, n − 1) from all non-excluded measurements. Jitter needs two.
Also report median and P95 without flagged measurements.

## Saved runs and detector revisions

A [run package](adr/0002-test-runs-are-folder-packages.md) contains
`recording.mov` and an atomically replaced `run.json`. A separate manifest
beside an unfinished live recording preserves its start time and settings
for recovery. Review reuses derived signals only when the movie, regions,
settings, frame count and algorithm version match.

Opening a run preserves its results and correction history. A successful,
confirmed reprocess replaces the baseline and clears undo and redo history.
The detector version is independent of the file format.

- **3** uses bracket midpoints for abrupt jumps, responses and manual frame
  choices. Frame zero keeps its timestamp.
- **4** records the median observed change C for suggested regions. With
  B = 18 − 16 × sensitivity, the threshold is max(B, C × min(0.35, B / 32)).
  Editing the box restores B.
- **5** retains rising samples below the motion threshold for actuation
  points below 50%, up to 64 samples or 8 MiB.
- **6** extends this history to all actuation points. Flat or falling samples
  clear it. Interpolation uses the sample immediately before the crossing.
