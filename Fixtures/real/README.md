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
