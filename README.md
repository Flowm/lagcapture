# LagCapture

An iPhone input-to-photon latency tester. The [v1 design](docs/DESIGN.md)
and [build plan](docs/PLAN.md) describe the full app. The iPhone app and Mac
CLI use the same analysis to measure button latency from video. The fixture
generator and offline Calibration Pattern provide known delays for testing
the detector.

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
The Mac tests cover detection, video geometry, exact frame reads, Corrections,
CSV output, saving, interrupted imports and Reprocess.
The simulator tests use an isolated library and a Debug-only copy of
`calibration-240.mov` in `ios/LagCapture/UITestCalibration.mov`. They check
region placement, Review, relaunch, cancellation, deletion, Compare, the
share sheet and Live Mode with a simulated camera.

## Analyze a Recording on iPhone

1. In **Runs**, choose **Import Video** and select **Files** or **Photos**.
   Photos requests access to the original video. A clip below 60 fps triggers
   a warning about the limits of frame sampling.
2. Scrub to a frame where both changes are visible. Drag **Input** over the
   button and **Response** over the part of the screen that changes. Drag
   the corner dots to resize. Pinch to zoom and double-tap to reset the view.
3. Choose the Actuation Point and adjust each region's Sensitivity as needed.
   For the calibration fixture, select **Key · 50%** and enter 50 ms as the
   Expected Latency under **Run details**.
4. Choose **Analyze**. If more than half of all Presses are rejected for long
   Holds within 20% of four or eight seconds, the app offers to multiply file
   times by 0.25 or 0.125. Accept only for a known slow-motion export.
5. In **Review**, expand a Press to inspect event frames and times. The typical
   interval uses the median of the lower bounds and the median of the upper
   bounds. **Edit** lets you change the title, description or Expected Latency.
   The accuracy section shows mean signed error, interval coverage and worst
   absolute error for included Measurements.

Runs are stored under **On My iPhone › LagCapture › Runs**. Each
`<id>.lagrun` contains a copy of the video and a versioned `run.json`.
A run appears after Analysis finishes. Cancelling an import leaves the
original untouched. Swipe a run to delete its whole folder.

## Review and correct a run

The timeline shows sampling uncertainty and Travel Range for each Measurement.
An orange triangle marks a gap and a cross marks an exclusion. Exclusions
stay on the timeline and in the CSV. Statistics, the histogram and Compare
use only included Measurements.

1. Open **Frame review**. Play the movie, scrub, step one frame at a time
   or jump between events. Frame numbers start at zero. The plots follow
   the displayed frame. Dashed lines mark each detection threshold and the
   Actuation Point.
2. Pause and select a Press under **Corrections**. Choose an event to move
   it to the current frame or delete it. Use **Add event** for a missing
   event and **Change pairing** to assign a Response. A Response can belong
   to only one Press. Deleting its Input leaves the Response available.
3. To accept a Rejected Press, use the estimated crossing if offered, or
   step to the Input Event and accept that frame. A Press without a usable
   Hold requires a manual choice. Corrections save as you make them.
4. To analyze the movie again, open **Detection Settings** in Review.
   Adjust regions, Sensitivity, Actuation Point, Time Scale or the Rest
   and Hold limits. **Reprocess** asks for confirmation. A successful
   replacement clears all Corrections. Cancellation or failure preserves
   the previous Analysis and Corrections.

## Compare and share

In **Runs**, tap **Compare** and select two to six runs in order. The first
is the baseline for median differences. The cumulative chart shows the share
of Measurements at or below each latency. Scroll the statistics sideways to
see all runs.

Use **Export CSV** in Review for one run or in Compare for a combined file
in selection order. The system share sheet opens only on request. Each
Press gets one row, including early, missed and rejected outcomes. Event
times use scaled seconds from the first frame. Durations use milliseconds.
Fields that do not apply are blank.

## Record a Live Run

1. Choose **New Live Run**. Select a supported rate of 240, 120 or 60 fps.
   The rear camera uses 1080p where available and 720p otherwise. The last
   run supplies the starting regions, Actuation Point and Sensitivity. Live
   camera time always starts at 1×.
2. Use the camera's native landscape orientation. The preview and movie
   share the same unrotated coordinates. Frame the button and screen at
   similar heights. Drag and resize the regions, pinch to inspect placement
   and adjust each Sensitivity. The
   meters show mean absolute brightness change from the first frame after
   placement, in 8-bit luma units.
3. Keep the scene still and tap **Lock**. The app meters the scene, locks
   focus and white balance, and targets an exposure of at most a quarter
   frame when the camera permits it. Exposure cannot exceed one frame.
   The **Setup Check** samples half a second of Rest. Warnings are advisory.
   Tap **Unlock** to reframe or meter again.
4. Choose **Start recording**. Rest for a second, press for a second, release
   for a second and repeat. The optional **Rhythm guide** starts with Rest
   and alternates low and high tones. Each completed Press gets a provisional
   outcome and a feedback tone. The speaker button mutes both. LagCapture
   records video without microphone audio.
5. Choose **Stop recording**. The app writes the last frames, runs Replay
   on the saved HEVC movie and opens **Review** with the final results.
   If analysis fails or you cancel, choose **Retry Analysis**. The original
   movie remains under **On My iPhone › LagCapture** until the run is saved.

### Setup Check and timing

Setup warnings use initial thresholds that still need testing on iPhone
recordings. Noise is mean absolute frame-to-frame change after subtracting
the change in average brightness. Flicker is the range of frame averages.
Contrast is average spatial standard deviation. Warnings appear for noise
above 4, flicker above 8, contrast below 6, or over 5% of pixels within two
levels of white or brighter. A change at the Response detection threshold
or a vertical separation over a quarter of the frame also triggers a warning.

The Live Preview samples up to 80 × 80 pixels per region and queues at most
eight frames. A slow detector loses preview frames. Review reports camera
drops, writer stalls, preview drops and gaps in the saved movie separately.
Final Analysis reads all pixels in both regions from that movie.

The Debug simulator test uses the calibration movie as its camera and
always passes the entire fixture to Replay on Stop. The Mac tests also
write a movie while the preview queue has no consumer, retry a failed
Analysis and compare the reopened movie with the saved results.

For the hardware check, repeat the [throughput check](#first-milestone-checks)
in **New Live Run**. In a Debug build, add the launch arguments
`-LAGCAPTURE_PREVIEW_DELAY_MS 25` to delay only the detector consumer.
Compare saved frame counts, gaps, writer stalls and preview drops with an
undelayed run at the same rate. Reanalyze the saved movie with the same
regions and settings and compare the event times and statistics. The test
camera, fixture and delay option are excluded from Release builds.

## Analyze a Recording on the Mac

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
   device heats up. Repeat with the [Live Preview](#setup-check-and-timing).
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

For interactive testing, choose **Input mode**. Select the full display or
a top, middle or bottom band. Fullscreen and pointer lock are optional.
Choose **Start input test** and press a key, mouse button or gamepad button.
The white area stays lit until all inputs are released. Escape returns to
setup. Losing focus or disconnecting a gamepad stops the test. Some system
shortcuts can still interrupt it. Gamepad polling adds at least one refresh
interval with no guaranteed upper limit.

Run `node --test stimulus/calibration.test.mjs` to check the page with
simulated refresh timestamps and input events. The page needs no Node installation.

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
