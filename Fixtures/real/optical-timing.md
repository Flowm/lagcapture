# Optical timing of the two recorded step patterns

The [development recordings](README.md#recorded-calibration-edges) show
a shortfall before detection. The traces cannot tell us whether Input
appeared late, Response appeared early, or capture affected the two
edges differently. Neither movie qualifies for the hardware accuracy set.

Run the checks without the movies. Set `LAGCAPTURE_REFERENCE_DIR` as in
the fixture instructions to include the originals.

```sh
swift test -c release -Xswiftc -enable-testing --package-path ios/LagCaptureKit --filter recordedCalibration
```

## What was requested

At `e24712c`, one frame of Travel puts the Input crossing on step 1.
With a simulated 143.85 Hz callback clock the page lights Input on tick
144, Response on 149 or 154, and clears both on 288 (counting from zero).
The Swift pattern uses the same step numbering. Neither schedules a
one-refresh advance. The existing `recordedCalibrationEdges` test checks
the detector against the visible frames and a 144 Hz synthetic display.

## What was recorded

`recordedCalibrationTiming` bypasses the detector. It pairs successive
Input and Response rises in order, then repeats the check for falls.
If the crossings lie between adjacent timestamps [I₀, I₁] and [R₀, R₁],
the delay bracket is [R₀ − I₁, R₁ − I₀]. Use its midpoint for the
estimate. Omit a pair if either crossing or the time between them spans
a camera gap. This removes only rise 17 in the second trace. The first
trace ends during the final Hold.

| Suffix | Median rise delay | Mean error | Brackets covering request | Covering one refresh less | Same-frame releases |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16b146e9 | 29.09 ms | −6.31 ms | 7/26 | 13/26 | 19/25 |
| 9508db1a | 62.33 ms | −5.47 ms | 10/29 | 12/29 | 24/30 |

These are raw luma 125 crossings. The detector interpolates Input at the
Actuation Point and can pick an earlier Response from a smaller change.
Its results can therefore differ from these midpoints. At luma 80 and
170 the optical medians stay the same. All 55 release brackets include
zero at all three thresholds. At 125, Response went dark one camera
frame after Input in the 12 releases that crossed in different frames.
The shortfall is already in the rising edges, and a fixed one-refresh
shift would still miss many pairs.

## Can sampling alone reproduce it?

`recordedCalibrationClock` keeps every original timestamp and replaces
the luma with ideal steps at 143.85 Hz, 144 refreshes per half-cycle.
It tries eight evenly spaced starting phases inside the first Input
bracket. The detector covers every programmed delay, including the
gap-flagged measurement. Worst absolute mean errors on unflagged
measurements are 0.083 and 0.310 ms. This isolates camera sampling and
pairing under ideal conditions. It does not simulate exposure, readout,
browser presentation or panel response.

## Next filming checks

1. Both originals are rotated 90° for playback. The patch centers are
   325 and 335 rows apart in the encoded 720-row images. Film in landscape
   with the patches on the same display **and encoded camera rows**.
   Verify the coordinates before recording a batch. Lock exposure and
   focus, use fixed refresh and keep only gap-free takes for accuracy.
2. On the [Stimulus Page](../../stimulus/index.html), select **1 step**,
   **Key 50%** and **Horizontal**. Record zero delay first and inspect
   both rising and falling edges optically. Use **Swap targets** to exchange
   the left and right targets. Repeat both arrangements at 5 and 10
   refreshes. A sign change with position would point to spatial skew.
   Similar release times alone cannot exclude effects specific to rises.
3. Compare the original pattern at `e24712c` with the current one-step
   pattern, which changes both fills in one SVG. Repeat with **Frame
   counter** enabled to keep drawing during Rest. Check the sequence near
   zero against the camera timestamps. At 240 fps filming a 144 Hz display,
   one number can legitimately appear in two consecutive camera frames.
   **Export timing CSV** records browser callbacks for each cycle.
   A callback count alone cannot identify when a change reached the panel.
4. Repeat on another fixed rate or browser, changing one variable at a
   time. If the discrepancy persists, measure both optical transitions
   independently with synchronized light sensors. Use fresh independent
   takes for `make -C ios test-calibration` with the original requested delays.
