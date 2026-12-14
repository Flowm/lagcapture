# Development and testing

## Build and test

See [Development](../README.md#development) for build and test commands.
Override the simulator with `make test-ios DESTINATION='platform=iOS Simulator,id=<UDID>'`.
UI tests use an isolated library, both bundled demos and a Debug-only
calibration movie with a known latency of 50 ms. The simulated camera always
passes the whole movie to analysis, even when the preview drops frames.

## Analyze a Recording on the Mac

From the repository root, generate a known latency of 50 ms and analyze it.

```sh
make fixtures
swift run -c release --package-path ios/LagCaptureKit lagcapture analyze \
  Fixtures/synthetic/calibration-240.mov --regions Fixtures/synthetic/calibration-240.json
```

Pass `--regions auto` to scan from the start of the movie. For example, use
`--regions auto --actuation mechanical` for the calibration fixture above.
The CLI reports the selected rectangles or fails if no pair is found.

To place regions manually, supply the two rectangles as `x,y,width,height` in
encoded pixels, Input first and Response second. The origin is at the top
left before rotation. This example uses the same regions as the calibration
fixture and prints JSON.

```sh
ios/LagCaptureKit/.build/release/lagcapture analyze Fixtures/synthetic/calibration-240.mov \
  --regions 32,120,192,48:288,120,192,48 --actuation mechanical --json
```

- `--actuation` accepts `mechanical` (50%), `mouse` or `gamepad` (90%), or a
  fraction greater than zero and at most one. A command-line value overrides
  the JSON Actuation Point. Without either, the default is 90%.
- `--input-sensitivity` and `--response-sensitivity` each range from 0 to 1
  and default to 0.75. Higher values detect smaller changes. Keep both regions
  still during the initial Rest of at least 400 ms.
- `--fps` overrides the track's nominal rate for gap detection. Frame timestamps
  still come from the file. Use `--time-scale 0.125` for a known 8× slowdown.
- `--exclude 2` omits the second Press from statistics if it is a Measurement.
  Repeat the option for more exclusions. All outcomes remain in the report.
- Text times are milliseconds. JSON times are seconds, with zero-based frame
  numbers. The event frame is the upper end of its sampling bracket.

See [Design](DESIGN.md) for detector thresholds and timing conventions.

## iPhone checks

Open **Diagnostics** using the gauge button in **Runs**. Use a Release
build on a physical iPhone for the throughput check. Select a
development team for signing and confirm the bundle ID `org.frcy.app.lagcapture`
before provisioning. Camera and Photos videos remain in Files under
**On My iPhone › LagCapture**. Remove diagnostic copies there when finished.
**Open file** reads an existing video in place.

1. Choose **Start recording**. Move something across the middle of the scene
   for several minutes. Two 128 × 128 regions centered at one-quarter and
   three-quarters of the frame width report pixel changes from the first frame.
   The app records without audio. Choose **Stop recording** to inspect the movie.
2. Record the device, OS, duration, camera drops, writer stalls, peak thermal
   state, slowest callback, received and saved frame counts, measured rate and
   gaps. At 240 fps a frame takes about 4.17 ms and a gap is over 6.25 ms.
   Look for sustained 1080p/240, matching counts, zero drops, stalls and gaps,
   and no thermal throttling. Check thermal behavior with Instruments if the
   device heats up. Repeat in **New Live Run** with the preview active.
3. Use **Choose video** on a known 240 fps Camera slow-motion video. Repeat
   with edited and iCloud-only versions. Compare frame counts, first-to-last
   span, median and longest interval to the unmodified original. Confirm that
   the slowed section retained capture timing. The app requests the original
   resource and reports timestamps. It cannot certify capture timing by itself.
4. Deny Camera and Photos access. Try the tutorial, demos and Files import.
   Confirm that the demo settings stay separate from live capture. Test
   interruptions, backgrounding and low storage. Recover a recording after
   relaunch and verify its original start time and settings.
5. Check the tutorial, editor and review in landscape, on small screens,
   with large text and with VoiceOver. Scrub a long 1080p movie frame by
   frame before and after the cache warms up. Verify the frame timestamps.

### Diagnosing live capture

Camera drops happen before delivery. Writer stalls count samples the
encoder refused. Preview drops can occur even when the movie is complete.
Only gaps in the saved movie flag measurements. Several missing frames can
form one gap.

In Debug, repeat a live run with `-LAGCAPTURE_PREVIEW_DELAY_MS 25` to delay
only the preview. Compare saved frame counts, gaps, writer stalls and preview
drops with the undelayed run. Reanalyze the same movie with identical settings
and regions. Event times and statistics should match the saved results.

Setup Check thresholds need validation in real lighting. Look for warnings
when resting noise exceeds 4 luma levels, flicker exceeds 8, spatial contrast
falls below 6, or over 5% of pixels are within two levels of white. Also test
a response at threshold and regions separated vertically by over a quarter
of the frame. Check for bias on high-ISO and finely textured recordings
before tuning the detector.

## Timing references

Run `make fixtures` on the Mac to regenerate six five-second HEVC movies under
`Fixtures/synthetic/`. The generator replaces its own files there and leaves
`Fixtures/real/` alone. Each movie has a JSON file with its seed, frame rate,
region rectangles in encoded pixels, true event times and Expected Latency.
All times in these files are seconds from the first frame.

- `button-{60,120,240}` samples the same two continuous Presses at each
  frame rate. A bright key moves against a dark background with constant
  mean brightness. The display reacts 37 ms after the midpoint of Travel.
- `calibration-{60,120,240}` films a simulated 60 Hz display at each camera
  rate. With six refreshes of Travel, a 50% Actuation Point and three
  refreshes of delay, the Expected Latency is 50 ms. At 240 fps the first
  Input Event is on frame 248 and the Response Event is on frame 260,
  counting from zero.

Open the [offline Stimulus Page](../stimulus/index.html) on a fixed-refresh
display. For a [filmed check](../Fixtures/real/optical-timing.md#next-filming-checks),
choose **1 step**, **Key 50%**, **Horizontal**, **Frame counter** and a
delay of **0**. Film in landscape with both targets level to minimize
rolling shutter. Keep the counter and outlines outside the regions.

Swap targets, then repeat at **5** and **10** frames. Test both actuation
presets at multiple refresh rates, including rates that do not divide the
camera rate evenly. Match the actuation point in LagCapture to the page.
Export the timing CSV before reloading. Compare completed cycles only.
Browser callbacks cannot establish the exact time a pixel lit up or a
physical switch registered.

Run `node --test stimulus/calibration.test.mjs` to check simulated refresh
timestamps and input events.

## Accuracy checks

`make test` runs Analysis twice per scenario, delaying the consumer on one
pass. It checks identical events and statistics and prints signed mean error
(bias), interval coverage, false detections and rejections. An extra Press
or a Measurement for a missing response counts as a false detection. Every
expected Press must have the intended outcome.

Regression limits for these deterministic scenarios are set before tuning
on real recordings. Device accuracy remains unverified.

- At 60, 120 and 240 fps, require all expected latencies inside the Uncertainty
  Intervals, both before and after HEVC encoding. Limit absolute bias to
  0.1 ms for the aligned Calibration Pattern and one camera period for the
  moving key. Check both events individually within one camera period.
- At each rate, test 128 moving-key Presses with varied timing. Require
  absolute mean signed error below 0.1 frame, at least 90% interval coverage
  and no extra or rejected Presses. Check both centered calibration presets
  (50% and 90%) with the same bias limit and full coverage.
- At 240 fps, sweep three seeds with uneven Travel and different frame phases.
  Test sensor noise, occlusion, blur, rolling shutter, PWM, missing responses, a
  dropped response frame, irregular timestamps and an 8× slowdown. Require
  zero false detections and rejections. Limit absolute bias to one frame,
  or two for the deliberately dropped frame. Require 80% interval coverage,
  or 50% for blur and rolling shutter, which shift the apparent transition
  beyond the sampling uncertainty model.
- [Real Calibration Pattern recordings](../Fixtures/real/README.md) require zero
  extra or rejected Presses, absolute bias within one frame and at least 90%
  interval coverage. The standard suite skips this test when no iPhone movies
  are present. Use `make test-calibration` to require gap-free iPhone recordings.
