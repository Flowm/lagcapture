# iPhone calibration recordings

Use short, unmodified iPhone movies of the offline [Calibration Pattern](../../stimulus/index.html)
with the two rectangles at equal height. Vary display refresh rate and delay.
Start with at least 400 ms of Rest and end after the last Release. Check the
page for skipped cycles and keep only recordings with uninterrupted timing.

Pair each `.mov` with a `.json` file of the same stem. The example below
describes two Presses at a 50% Actuation Point with a three-refresh delay
on a 60 Hz display. Use the actual rectangles in the encoded video and the
measured refresh rate when calculating Expected Latency in seconds.

```json
{
  "fps": 240,
  "actuationPoint": 0.5,
  "expectedLatency": 0.05,
  "pressCount": 2,
  "regions": {
    "input": { "x": 32, "y": 120, "width": 192, "height": 48 },
    "response": { "x": 288, "y": 120, "width": 192, "height": 48 }
  }
}
```

`make -C ios test-kit` runs each movie at two processing speeds. Record the device,
display, refresh rate and pattern settings with the fixture. The limits in
the [testing guide](../../ios/docs/TESTING.md#accuracy-checks) apply before any
tuning on these movies.

For a hardware accuracy check, run `make -C ios test-calibration`. It fails if no
recordings are present, if a movie has timestamp gaps, or if any accuracy
limit fails. Keep the development movies below separate from this set.

## Recorded calibration edges

The two `*-luma.json` traces come from 720p/240 iPhone recordings made
after the algorithm 6 changes. Both show a 143.85 Hz display, one refresh
of Travel, 50% actuation and side-by-side rectangles. Each sample contains
the original presentation timestamp in 1/60000 s ticks and the rounded
mean 8-bit luma of a 32 × 32 patch inside each rectangle. Patch centers
are in encoded coordinates before rotation. To reproduce the samples, decode
the original HEVC luma plane in presentation order without rotation or range
conversion. For each center (x, y), average columns x−16 through x+15 and
rows y−16 through y+15, rounding half up. Keep every frame and its original
timestamp, including the gaps. The traces contain no images.

`make -C ios test-kit` replays the traces at two processing speeds. A separate count
of dark-to-light transitions across luma 125 supplies the optical reference
frames. The test checks each Input and Response within one camera frame
and also runs the matching synthetic pattern at 144 Hz. To include full
movie decoding and Auto-detect, point `LAGCAPTURE_REFERENCE_DIR` at the
original movies and run the test below. Each requested recording must
match exactly one file. The tests accept the original export ending in
`-<suffix>.mov` or the short name `<suffix>.mov`. Keep the original files
outside the checkout. Without the environment variable, the calibration
test runs only the numeric traces and synthetic patterns.

```sh
LAGCAPTURE_REFERENCE_DIR=/path/to/lagcapture-reference \
  swift test -c release -Xswiftc -enable-testing --package-path ios/LagCaptureKit --filter recordedCalibrationEdges
```

The following measurements and coverage counts were taken with revision 6.

| Movie suffix | Requested delay | Camera gaps | Presses | Center patch median | Full movie median | Full movie mean error | Interval coverage of requested delay |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16b146e9 | 5 refreshes, 34.76 ms | 2 | 26 | 29.09 ms | 28.93 ms | −6.68 ms | 7/26 |
| 9508db1a | 10 refreshes, 69.52 ms | 3 | 30 | 62.33 ms | 62.37 ms | −4.80 ms | 10/30 |

On the originals, all 56 Input frames and 50 Response frames matched
the center patch crossings exactly. The other six Responses were one
frame earlier. Both recordings miss the programmed-delay accuracy limits,
including on cycles without camera gaps. Excluding the one flagged Press
in the second recording gives 9/29 coverage and a mean error of −6.22 ms.
The page reported no new missed refreshes during the recordings. Its
callback counter cannot verify when the display presented each change.
These clips test detection of visible events. Keep them separate from
the gap-free accuracy set. See the [optical timing checks](optical-timing.md)
for raw rise and release timing, ideal steps on the recorded timestamps
and a plan for the next recordings.

### Portrait calibration with different starting phases

Two more 720p/240 movies show the vertical one-step pattern at 50%
actuation with a ten-refresh delay. Run both with the original exports.

```sh
LAGCAPTURE_REFERENCE_DIR=/path/to/lagcapture-reference \
  swift test -c release -Xswiftc -enable-testing --package-path ios/LagCaptureKit --filter recordedPortraitCalibration
```

The test checks Auto-detect and matches each accepted Input and Response
within one frame of independent rising edges. Reproduce the crossings
as above using luma 125 and encoded patch centers (548, 340) for Input
and (408, 340) for Response. Both movies have gaps, so these checks
cover visible events only.

- `bd5ed754` starts with 312 ms of Rest. Reject that first Press and
  measure the following 20.
- `7ceb5464` starts with both bars lit. Ignore the opening Release,
  measure nine Presses and reject the final truncated Hold.

To stress placement separately from timing, take every fourth frame
starting at frame zero for 480 samples. Feed the unrotated plane to
`RegionDiscovery` at 60 Hz with luma scaled as
`clamp(round((Y - 16) * gain) + 16, 0, 255)`. At gains from 1.0 to 2.4
in increments of 0.2, both movies should place Input around (548, 340)
and Response around (408, 340). Before revision 7 both scans failed
from 1.4 onward. This simulates spill in a brighter preview. Always
measure events on the unmodified recording.

### Calibration stress checks

The revision 8 placement comparison used the first 600 samples at 60 Hz
from each of the four calibration movies above. Reduce the unrotated
luma plane to 160 × 90 by area averaging. Check for early placement every
half second from two seconds onward, then use the full eight-second scan.
Both boxes must cover their own reference patch centers and Input must
carry a calibrated midpoint. The 320 cases included changes in starting
phase, gain, clipping, uneven lighting, motion, an unrelated brighter
flash, noise and dropped samples. Revision 7 passed 176 cases. Pairing
flashes by their transitions passed 313. Comparing the candidate boxes
at all three contrast cutoffs passed 320. These are development cases
derived from the same four movies.

After tuning, repeat on later footage starting at 10.1 seconds. Take 552
samples per movie and start at offsets 0, 12, 25, 37, 49 and 61. Combine
one to two grid cells of camera shake, ±9 luma noise, an unrelated flash
and dropped samples with gains 0.67, 1.4, 1.95 and a varying gain from
0.78 to 1.92. Revision 7 passed 17 of these 96 placement checks and
revision 8 passed 96. This tests other intervals of the same scenes.

For response timing, keep each original timestamp and estimate preview
levels from the 5th and 95th percentiles of the original patch traces.
Apply gain around luma 16 to Response only. Add spill from the original
Input rise until just before the Response rise, then clamp to 16–235.
Use gains 0.75, 1 and 1.25 with offsets −45, 0, 20, 40 and 60. Check
the 85 usable presses against the original crossings within one frame.
The revision 7 absolute difference passed 635 of 1,275 cases, a fixed
half-contrast threshold passed 1,246 and the adaptive threshold passed
1,275. These variations test detection, not display timing accuracy.

Run `make -C ios test-kit` for the public trace and synthetic regressions.
They include shifted exposure, spill, meter restarts, irregularly spaced
flashes, swapped positions, distractors and rejection of slow light changes.

## Local zone discovery check

Keep the six original reference movies in a separate directory. Run this
from the repository root with the path to that directory.

```sh
LAGCAPTURE_REFERENCE_DIR=/path/to/lagcapture-reference \
  swift test -c release -Xswiftc -enable-testing --package-path ios/LagCaptureKit --filter recordedRegionDiscovery
```

The check compares each measured Response against independently sampled
display changes, allowing 35 ms for the coarse 60 Hz reference and rounding.
This identifies missed flashes and accidental pairing with releases. It
doesn't establish the time a physical switch closed. The three omitted
flashes are a truncated Hold and two Presses with insufficient Rest.

The following results use 240 fps for gap detection, default Sensitivity
and the same rectangles in both detectors. Algorithm 4 learns contrast
during Auto-detect. Algorithm 3 received the rectangle coordinates manually.

| Movie suffix | Scene | Actuation | v3 measured | v4 measured | v4 with gaps |
| --- | --- | ---: | ---: | ---: | ---: |
| 0c0f104b | Calibration bar | 50% | 0 | 18 | 10 |
| 42473154 | Gamepad and screen band | 90% | 4 | 17 | 9 |
| 53656ecd | Keyboard and screen band | 50% | 10 | 20 | 12 |
| 8b96cfd5 | Calibration step | 50% | 3 | 20 | 9 |
| 408246c1 | Keyboard and screen band | 50% | 3 | 21 | 11 |
| video.mov | Gamepad and on-screen indicator | 90% | 11 | 19 | 0 |

The two calibration medians were 31.70 ms and 35.44 ms, respectively.
The page displayed 34.73 ms and 41.79 ms. Both recordings contain timing
gaps. Keep the discrepancy visible and use clean captures for accuracy
checks. These six movies were used for development and are not an
independent validation set.

### Auto-detect scan length

These are seconds of movie examined from the beginning of each clip.
The earlier implementation always read eight seconds. The first early
check is at two seconds, then every half second on a sampled frame.

| Scene | Movie suffix | Scan (seconds, rounded) |
| --- | --- | ---: |
| Calibration bar | 0c0f104b | 3.0 |
| Gamepad and screen band | 42473154 | 6.0 |
| Keyboard and screen band | 53656ecd | 7.0 |
| Calibration step | 8b96cfd5 | 2.5 |
| Keyboard and screen band | 408246c1 | 7.5 |
| Gamepad and small indicator | video.mov | 8.0 |
| Recorded calibration edges | 16b146e9, 9508db1a | 3.0 each |

Stopping at the first plausible moving edge lost five presses on
`408246c1`. Requiring the newest press to confirm the same edge restored
all 21. The six development clips retained all 115 expected measurements.
Run both recording checks above after changing placement. Check the
resulting events across the whole movie, even when the scan ends early.

## Capture throughput on iPhone 16 Pro

Sixteen saved 1080p/240 live runs covering 381 seconds reported 4,235
camera drops, 37 writer stalls and 21 preview drops. The recordings had
3,824 timestamp gaps. Several missing frames can share one gap.

To isolate the camera delivery policy, a temporary Release build based on
`854d930` recorded about eight seconds per case with a locked rear camera,
preview layer, live analysis of two default regions and HEVC writing.
Each movie was inspected in presentation order. The first drop with late
frame discard enabled was `FrameWasLate` at both resolutions.

| 240 fps | Discard late frames | Camera drops | Writer stalls | Movie gaps | MB/min |
| --- | --- | ---: | ---: | ---: | ---: |
| 1080p | Yes | 76 | 4 | 66 | 432 |
| 1080p | No | 0 | 3 | 1 | 431 |
| 720p | Yes | 40 | 0 | 32 | 190 |
| 720p | No | 0 | 4 | 1 | 189 |

All four trials stayed at nominal thermal state and reported zero
preview drops. The two trials that allowed late frames still had gaps
of 16.6 and 20.8 ms respectively. The test preceded changes to writer
priority and HEVC frame reordering. Repeat the multi-minute
[throughput check](../../ios/docs/TESTING.md#iphone-checks) to assess
sustained performance with those changes.

As a separate check, scaling the six reference movies to 1280 × 720
with area averaging and re-encoding to HEVC at 25 Mbit/s preserved all
frame counts and gaps. Auto-detect found both regions in all six.
Five kept their measurement counts. The keyboard clip ending in
`408246c1` went from 21 to 15. This includes a second compression pass,
so check small moving edges at native 720p before relying on them.
