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

`make test` runs each movie at two processing speeds. Record the device,
display, refresh rate and pattern settings with the fixture. The limits in
the [project README](../../README.md#accuracy-checks) apply before any
tuning on these movies.

For a hardware accuracy check, run `make test-calibration`. It fails if no
recordings are present, if a movie has timestamp gaps, or if any accuracy
limit fails. Keep the development movies below separate from this set.

## Local zone discovery check

Keep the six original reference movies in a separate directory. Run this
from the repository root with the path to that directory.

```sh
LAGCAPTURE_REFERENCE_DIR=/path/to/lagcapture-reference \
  swift test -c release --package-path ios/LagCaptureKit --filter recordedRegionDiscovery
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
[throughput check](../../README.md#first-milestone-checks) to assess
sustained performance with those changes.

As a separate check, scaling the six reference movies to 1280 × 720
with area averaging and re-encoding to HEVC at 25 Mbit/s preserved all
frame counts and gaps. Auto-detect found both regions in all six.
Five kept their measurement counts. The keyboard clip ending in
`408246c1` went from 21 to 15. This includes a second compression pass,
so check small moving edges at native 720p before relying on them.
