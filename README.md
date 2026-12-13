# LagCapture

An iPhone input-to-photon latency tester. The [v1 design](docs/DESIGN.md)
and [build plan](docs/PLAN.md) describe the full app. The current build checks
camera throughput and video timing. It does not measure button latency yet.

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
