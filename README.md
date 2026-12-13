# LagCapture

An iPhone input-to-photon latency tester. The [v1 design](docs/DESIGN.md)
and [build plan](docs/PLAN.md) describe the full app. The iPhone diagnostic
build checks camera throughput and video timing. The fixture generator and
offline Calibration Pattern provide known delays for testing the upcoming
latency detector.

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
