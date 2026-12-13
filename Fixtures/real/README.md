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
