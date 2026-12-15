# How LagCapture measures latency

Live runs, imports and demos use the same analysis of the [saved recording](adr/0001-recording-is-the-source-of-truth.md).
See the [glossary](../GLOSSARY.md) and [accuracy checks](../ios/docs/TESTING.md#accuracy-checks).

## Frames and regions

During capture, the HEVC writer gets each frame before the live preview.
The preview can skip samples under load. Final analysis reads both regions
at full resolution from the saved movie, using its frame timestamps.

Auto-detect pairs repeated screen changes with earlier button motion.
Analysis keeps both regions fixed in unrotated, encoded pixels. Each has
its own sensitivity. Optional flicker reduction compensates for brightness
changes shared with the background without modifying the recording.

Imports use the file’s timestamps. A Photos original can still have uncertain
capture timing. Apply a time scale only for a known slowdown. The nominal
frame rate determines the threshold for flagging gaps.

## From motion to a measurement

1. Compare each input image with the resting and held images. Reject presses
   with too little contrast or outside the timing limits. By default, rest
   must last at least 400 ms and hold must last 100 ms to 2 s.
2. Compute progress as `distance to rest / (distance to rest + distance to hold)`.
   Interpolate the first crossing of the [actuation point](adr/0003-input-event-at-actuation-point-via-press-protocol.md).
   If progress jumps from 0 to 1 in one frame, use the midpoint between
   the two frame timestamps regardless of the actuation point.
   Presets assume 50% travel for mechanical keys and 90% for mouse and
   gamepad buttons. The travel range shows how much that assumption matters.
3. Search from the start of travel until 500 ms after actuation or the next
   press, whichever comes first. A response needs two consecutive samples
   above threshold or one at twice the threshold. Time the response halfway
   between the first changed frame and the preceding frame. Count early
   and missed responses separately. Omitting them can bias the statistics.

## Statistics

If the input and response times fall within [I₀, I₁] and [R₀, R₁], latency
falls within [R₀ − I₁, R₁ − I₀]. This interval covers sampling uncertainty.
Rolling shutter and the assumed switch position can introduce further error.

A gap longer than 1.5 nominal frame periods between the start of travel and
the response flags the measurement. All non-excluded measurements contribute
to min, max, mean, median, P95 (type 7) and jitter (sample standard deviation,
n − 1). Jitter needs two measurements. Report median and P95 again without
flagged measurements.

## Saved runs and detector revisions

A [run package](adr/0002-test-runs-are-folder-packages.md) contains
`recording.mov` and an atomically replaced `run.json`. A separate manifest
preserves the start time and settings of an interrupted recording.

Opening a run preserves its results and correction history. A successful
reprocess replaces the results and clears undo and redo history. The
[detector revision](../ios/LagCaptureKit/Sources/LagCaptureCore/ButtonDetector.swift)
is independent of the file format, so earlier timing rules remain identifiable.
