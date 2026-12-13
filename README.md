# LagCapture

An iPhone input-to-photon latency tester. The [v1 design](docs/DESIGN.md)
and [build plan](docs/PLAN.md) describe the full app. The iPhone diagnostic
build checks camera throughput and video timing. The Mac CLI measures button
latency from saved Recordings. The fixture generator and offline Calibration
Pattern provide known delays for testing the detector.

## Build and test

Use Xcode 27.2 and an iOS 27 simulator. Open `ios/LagCapture.xcodeproj`
and select the shared `LagCapture` scheme, or run these from the repository root.

```sh
make build
make test
make test-ios
```

The simulator default is iPhone 18 Pro. Override it with
`make test-ios DESTINATION='platform=iOS Simulator,id=<UDID>'`.
The Mac tests write and read a short HEVC movie with one missing frame.
The simulator test checks launch and recovery when the camera is unavailable.

## Analyze a Recording

From the repository root, generate a known 50 ms delay and analyze it.

```sh
make fixtures
swift run -c release --package-path ios/LagCaptureKit lagcapture analyze \
  Fixtures/synthetic/calibration-240.mov --regions Fixtures/synthetic/calibration-240.json
```

For another video, supply the two rectangles as `x,y,width,height` in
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

Analysis v1 uses Accelerate to compare matching brightness pixels. It detects
Travel when the mean absolute difference from Rest reaches `18 − 16 × Sensitivity`
luma levels. The Hold must differ from Rest by at least twice that threshold.
Progress is the distance from Rest divided by the sum of distances from Rest
and Hold. The detector interpolates the first Actuation Point crossing and
uses the first visibly changed response frame. An unstable candidate that
would need more than 64 MiB of Input history is rejected. Sensitivity defaults
and stability limits still need validation on real recordings.

## First milestone checks

Use a Release build on a physical iPhone for the throughput check. Select a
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
   device heats up. Repeat with the full Live Preview in milestone 5.
3. Use **Choose video** on a known 240 fps Camera slow-motion video. Repeat
   with edited and iCloud-only versions. Compare frame counts, first-to-last
   span, median and longest interval to the unmodified original. Confirm that
   the slowed section retained capture timing. The app requests the original
   resource and reports timestamps. It cannot certify capture timing by itself.
4. The account owner links the repository in App Store Connect. Select
   `ios/LagCapture.xcodeproj` and the shared scheme for Xcode Cloud. Build
   and test pull requests on the simulator. Archive `main` with cloud-managed
   signing for internal TestFlight. Verify both workflows from a clean clone.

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

Open [the Stimulus Page](stimulus/index.html) directly on the display under
test. It runs offline and starts the Calibration Pattern after measuring 60
refresh intervals. Use a fixed refresh rate. Film both rectangles at the
same height, excluding the outlines, labels and green marker from the regions.
Set the app's Actuation Point to match the page when analyzing the Recording.
Use the displayed Expected Latency for that display's measured rate. A missed
refresh cancels the cycle and returns both rectangles to Rest. Discard that
cycle from accuracy checks. The pattern checks timing through the video
pipeline. It cannot establish when a physical switch actuates.

Run `node --test stimulus/calibration.test.mjs` to exercise the page script
with simulated refresh timestamps. The page itself needs no Node installation.

## Accuracy checks

`make test` runs Analysis twice per scenario, delaying the consumer on one
pass. It checks identical events and statistics and prints signed mean error
(bias), interval coverage, false detections and rejections. An extra Press
or a Measurement for a missing response counts as a false detection. Every
expected Press must have the intended outcome.

Regression limits for these deterministic scenarios are set before tuning
on real recordings. Device accuracy remains unverified.

- At 60, 120 and 240 fps, require all expected delays inside the Uncertainty
  Intervals, both before and after HEVC encoding. Limit absolute bias to
  0.1 ms for the aligned Calibration Pattern and one camera period for the
  moving key. Check both events individually within one camera period.
- At 240 fps, sweep three seeds with uneven Travel and different frame phases.
  Test partial occlusion, blur, rolling shutter, PWM, missing responses, a
  dropped response frame, irregular timestamps and an 8× slowdown. Require
  zero false detections and rejections. Limit absolute bias to one frame,
  or two for the deliberately dropped frame. Require 80% interval coverage,
  or 50% for blur and rolling shutter, which shift the apparent transition
  beyond the sampling uncertainty model.
- [Real Calibration Pattern recordings](Fixtures/real/README.md) require zero
  extra or rejected Presses, absolute bias within one frame and at least 90%
  interval coverage. The test is skipped when no iPhone movies are present.
