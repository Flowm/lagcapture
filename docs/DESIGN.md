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

For the calibration pattern, Auto-detect finds patches whose brightness
varies over time. It tries several contrast cutoffs and scores each pair
by the area and contrast of its weaker bar. It estimates each patch's
dark and lit levels from the 5th and 95th percentiles. Input must light
first on at least two complete overlapping pulses. On each matched pulse
Response must step up sharply and the bars must go dark within two
preview samples of each other. The guide is optional. There is no prescribed
interval between pulses. If the preview cannot resolve their order, place
the boxes manually.

The live meters for these bars show brightness above the estimated dark
level, even when the preview starts during a flash. After camera lock,
each meter updates its dark reference once the brightest and darkest
levels sustained over two consecutive readings differ by at least half
the contrast measured during placement. This only changes the display.

In the recording, analysis measures positive changes in mean brightness
from Rest for Input and from just before travel for Response. At default
sensitivity, the Response threshold is half the larger of the preview
contrast and the strongest rise sustained across two adjacent samples in
that press's search window. The chart and live meters show the preview
threshold.
Using the observed rise protects against spill when camera lock increases
contrast. The preview floor prevents treating a small reflection alone as
a response. The expected latency never enters the search.

Since revision 7 a paired Input carries its dark-to-lit midpoint. Analysis
waits for two consistent dark samples to establish Rest, counting from
the first. If camera lock darkens even the lit bar below that midpoint,
revision 9 checks for a lower stable level before the first press.
Frame indices stay unchanged. Revision 7 used absolute differences and an
estimate of spill for Response. Manual boxes, physical buttons and older
runs without a midpoint use the first frame as Rest.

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
   between the first changed frame and the preceding frame. A change at
   the deadline can be confirmed by the following sample as long as it
   precedes the next press. Revision 8 required confirmation by the deadline
   when estimating contrast. Count early and missed responses separately.
   Omitting them can bias the statistics.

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
