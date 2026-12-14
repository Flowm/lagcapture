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
The simulator tests use an isolated library and the bundled demo copy of
`calibration-240.mov` in `ios/LagCapture/UITestCalibration.mov`. They check
region placement, Review, relaunch, cancellation, deletion, Compare, the
share sheet and Live Mode with a simulated camera.

## Analyze a Recording on iPhone

For a camera-free walkthrough, choose **Import Video › Try demo › Analyze**.
The bundled five-second movie has regions, a 50% Actuation Point and a 50 ms
reference delay already set. It saves as a labeled demo in Runs. Live setup
skips demos when restoring previous settings.

1. In **Runs**, choose **Import Video** and select **Files** or **Photos**.
   Photos supplies the original video resource. The app labels its timing
   as unverified because the timestamps may reflect an earlier export.
   A clip below 60 fps triggers a warning about frame sampling.
2. Scrub to just before a series of presses and tap **Auto-detect**.
   The app looks ahead up to eight seconds and stops early when repeated
   presses reveal a clear pair. Include several presses with a bright screen
   response. Check that **Input** covers the moving key or
   button and **Response** sits inside the changing part of the screen.
   Use **Undo** to restore the previous pair or drag the boxes and resize
   with the corner dots. Pinch to zoom and double-tap to reset the view.
   Auto-detect is optional and also available in **Reprocess › Place regions**.
   It leaves both boxes unchanged if it can't find a pair.
3. Use **Settings** above **Analyze** to choose the Actuation Point, adjust
   Sensitivity or reduce lighting flicker. **Run details** opens the same
   form as in live setup. For the calibration fixture, select **Key · 50%**
   in Settings and enter 50 ms as the Expected Latency in Run details.
4. Choose **Analyze**. If most Holds last about two, four or eight seconds,
   the app asks about slow motion. A four-second Hold could be a 500 ms
   Hold slowed by 8× or a one-second Hold slowed by 4×. Choose the known
   export speed or **Keep file timing** if unsure.
5. In **Review**, expand a Press to inspect event frames and times. The typical
   interval uses the median of the lower bounds and the median of the upper
   bounds. **Edit** lets you change the title, description or Expected Latency.
   The accuracy section shows mean signed error, interval coverage and worst
   absolute error for included Measurements.

Runs are stored under **On My iPhone › LagCapture › Runs**. Each
`<id>.lagrun` contains a copy of the video and a versioned `run.json`.
A run appears after Analysis finishes. Cancelling an import leaves the
original untouched. Swipe left on a run to delete it. To remove several,
tap **Select**, choose the runs or tap **Select All**, then tap the trash
button and confirm the count. Deleting a run permanently removes its
recording, results and corrections from LagCapture. The original import
in Photos or Files stays in place.

## Review and correct a run

The timeline shows sampling uncertainty and Travel Range for each Measurement.
An orange triangle marks a **flagged** press. The saved video has a gap
longer than 1.5 frame periods between the start of button travel and the
response. At 240 fps that's over 6.25 ms. The gap can make the timing less
precise. The press counts in the main statistics unless you exclude it.
The unflagged median and P95 omit all flagged presses. A cross marks an
exclusion. Excluded measurements stay on the timeline and in the CSV.

1. Tap a point on the latency chart or expand a Press and choose **Review
   this press** to jump to its event. In **Frame review**, drag the chart
   left to advance or right to rewind. Pinch to zoom around the fixed center
   line. At high zoom, the vertical lines mark individual frames. Release
   to snap to the nearest frame. The first open reads the movie. Later
   opens can reuse cached signals, which iOS may discard. Input and Response
   share a brightness scale. Dashes mark thresholds and triangles mark events.
   The tortoise and hare buttons adjust playback from 0.125× to 2×.
   Use the buttons beside the Press below the chart to jump between presses.
2. Tap **Add Input** or **Add Response** to mark the displayed frame.
   During playback, either button pauses the movie and marks the frame at the tap.
   A Response pairs with an unmatched Input from the start of Travel to
   500 ms after actuation. The search stops at the next Press. A Response
   before actuation counts as an Early Response.
   If you add the Input second, the app pairs it only if exactly one
   unpaired Response fits. **Undo** reverses the last edit and any pairing
   it made. **Edit history** also offers **Redo** and **Reset corrections**.
   Accepted events keep their original timestamps across detector updates.
   History survives relaunch. Reset returns to the state before the first
   tracked edit, keeping any older corrections made before history was available.
   Expand the Press row for manual pairing, exclusions, moving or deleting
   events. To move an event, choose **Move**, scrub and tap **Use frame**.
3. To accept a Rejected Press, use the estimated crossing if offered, or
   step to the Input Event and accept that frame. A Press without a usable
   Hold requires a manual choice. Corrections save as you make them.
4. To analyze the movie again, open **Detection Settings** in Review.
   Adjust regions, Sensitivity, Actuation Point, Time Scale or the Rest
   and Hold limits. **Reprocess** asks for confirmation. A successful
   replacement clears all Corrections. Cancellation or failure preserves
   the previous Analysis and Corrections.

## Compare and share

In **Runs**, tap **Select**, choose two to six runs, then tap **Compare**.
The first selected run is the baseline for median differences. **Select All**
adds remaining runs in the order shown. The cumulative chart shows the share
of Measurements at or below each latency. Scroll the statistics sideways to
see all runs.

Open **Export** and choose **Share original video** to share the saved movie
without overlays, corrections or re-encoding. Compare can share all selected
movies. Imported originals retain any audio and embedded metadata, including
location if present, even when playback is muted in frame review.

For data, choose **Export CSV** in Review or in Compare for a combined file
in selection order. The system share sheet opens only on request. Each
Press gets one row, including early, missed and rejected outcomes. Event
times use scaled seconds from the first frame. Durations use milliseconds.
Fields that do not apply are blank. The CSV includes run IDs and titles.
For videos imported from Files, the title defaults to the filename without
its extension. Edit the title before sharing if it contains private details.

## Record a Live Run

1. Choose **New Live Run**. The format picker offers 720p and 1080p at
   each supported rate of 240, 120 or 60 fps. Each new run starts at
   **720p · 240 fps** when available. Otherwise the app picks the fastest
   available rate, preferring 720p at that rate. Tap the format to change it
   before locking. Choose 1080p for small buttons or fine edges.
   The boxes start centered with **Response** above **Input**. The last
   non-demo run supplies detection settings such as Actuation Point and
   Sensitivity. Live camera time always starts at 1×. Returning to the
   same setup keeps your chosen format and box positions.
2. Frame in portrait or landscape. The preview fits the whole frame
   between the controls by default. Tap the diagonal arrows beside **Guide**
   to fill the screen or switch back to Fit. Pinch to zoom and drag the
   image to pan. These gestures affect only the preview. The movie keeps the full
   frame and its starting orientation. Drag and resize the boxes to select
   the regions for analysis. Or tap **Auto-detect** before **Lock**.
   Start at rest and follow the repeated **Press** and **Release** prompts.
   Turn on **Guide** for matching tones. The scan stops when it finds a clear
   pair or after eight seconds. No movie is saved by the scan.
   Verify the boxes before recording.
   A moving hand can obscure the button or be mistaken for it. If that happens,
   reframe the button from the side or place its box manually.
   Use **Settings** beside **Run details** to adjust the Actuation Point,
   Sensitivity and flicker reduction. The meters show mean absolute brightness
   change since placement, in 8-bit luma units.
3. Keep the scene still and tap **Lock**. The app meters the scene, locks
   focus and white balance, and targets an exposure of at most a quarter
   frame when the camera permits it. Exposure cannot exceed one frame.
   The **Setup Check** samples half a second of Rest. Warnings are advisory.
   Tap **Setup Check** for all readings or **Unlock** to reframe or meter again.
4. Choose **Start recording**. Begin with the button released. **Guide**
   switches visual prompts and sound on or off. Press on the high tone
   and release on the low tone. The default cycle allows 750 ms of rest
   and 500 ms of holding, or about 48 presses per minute. The guide adjusts
   to custom Rest and Hold limits. Completed Presses get a feedback tone.
   Results stay visible with the guide off. The tones follow media volume,
   even in Silent mode. They mix with other audio and use the current audio
   output, including connected headphones. LagCapture records without
   microphone audio.
5. To start over, tap **Reset** and confirm **Discard and restart**.
   This discards the current take and immediately restarts the timer, guide
   and Press count. Camera lock, regions, settings and run details stay in
   place. **Cancel** lets the current recording continue.
6. Choose **Stop recording**. The app writes the last frames, runs Replay
   on the saved HEVC movie and opens **Review** with the final results.
   If analysis fails or you cancel, choose **Retry Analysis**. The original
   movie remains under **On My iPhone › LagCapture** until the run is saved.

**Run details** opens in a partial sheet like **Settings**. Tap a field
to bring up the keyboard or drag the sheet up for more space.
Opening **Run details** or switching apps during setup pauses the camera.
When you return to setup, LagCapture reopens the camera with both boxes
and your settings intact. If the camera was locked, it meters and locks
again. Switching apps during recording ends the recording. Returning
does not start another recording.

After an interruption, check **Runs › Unfinished recordings**. Choose
**Recover recording** to retry Analysis with the original start time and
settings, or **Discard** to remove the temporary files. Keep the matching
`Camera-<id>.mov` and `Camera-<id>.json` files together until recovery finishes.
An interrupted movie may be unplayable. Runs also lists unreadable saved
folders so you can inspect them in Files.

### Reduce lighting flicker

If both meters jump with the scene still, try **Reduce lighting flicker**
under **Sensitivity**. This option is also available when importing or
reprocessing video. Keep some stationary background visible outside the
two boxes. The detector samples up to 192 background points and looks for
a shared brightness shift from the first frame. At least 16 samples are
required and 60% must agree within four luma levels. The correction removes
at most 32 levels in the direction of each region’s brightness change.
It uses no averaging across frames. The original video and raw Setup Check
readings stay unchanged.

This option starts off. It targets global light fluctuations and can miss
rolling bands, local screen flicker or strong pulses. A display filling the
background can bias the correction. Compare the graphs with the option off
if unsure, or use steady lighting.

### Setup Check and timing

Setup warnings use initial thresholds that still need testing on iPhone
recordings. Noise is mean absolute frame-to-frame change after subtracting
the change in average brightness. Flicker is the range of frame averages.
Contrast is average spatial standard deviation. Warnings appear for noise
above 4, flicker above 8, contrast below 6, or over 5% of pixels within two
levels of white or brighter. A change at the Response detection threshold
or a vertical separation over a quarter of the frame also triggers a warning.

The Live Preview samples up to 80 × 80 pixels per region and queues at most
eight frames. Final Analysis reads all pixels in both regions from the movie.
The counters in Review describe different stages of recording.

- **Camera drops** count samples the camera reported dropping before delivery.
- **Writer stalls** count delivered samples the encoder couldn't accept.
  The app skips preview analysis of those frames too.
- **Live Preview drops** count samples missed by the preview. A slow preview
  can miss a sample that was successfully recorded.
- **Gaps** count long intervals in the saved video. Several consecutive
  missing frames can produce one gap. Only the recorded timing determines
  whether a measurement is flagged.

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
camera and delay option are excluded from Release builds.

## Analyze a Recording on the Mac

From the repository root, generate a known 50 ms delay and analyze it.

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

Algorithm 6 uses Accelerate to compare matching brightness pixels. The
Input threshold confirms motion. At every Actuation Point, the detector
keeps the rising signal before confirmation, up to 64 frames or 8 MiB of
region samples. A flat offset ends this history so it cannot shorten Rest.
The preceding samples distinguish gradual movement from an abrupt jump
and include Responses and frame gaps during that motion.
The base threshold is `18 − 16 × Sensitivity` luma levels. Auto-detect also
measures the typical change in each box. The threshold is at least 18.75% of
that change at default Sensitivity, so light spilling from one region into
the other is less likely to trigger an event. Moving or resizing a box
restores the manual threshold for that box. The Hold must differ from Rest
by at least twice the Input threshold.
Progress is the distance from Rest divided by the sum of distances from Rest
and Hold. The detector interpolates continuous Travel. Abrupt Rest-to-Hold
jumps, Response Events and manual frame choices use the midpoint of the
actual timestamp bracket. Frame zero keeps its timestamp. A weak Response needs a second consecutive
sample above threshold. A single frame at twice the threshold is sufficient.
An unstable candidate that would need more than 64 MiB of Input history
is rejected. Older saved measurements retain their original timing until
**Reprocess**.

Live meters mark the detection thresholds. Setup Check uses the initial
Rest on import and suggests more light or lower Sensitivity when noise
approaches a threshold. Expand a Press with a warning to check for movement
before the Press or a change in the resting image. Sensitivity defaults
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
refresh intervals. Use a fixed refresh rate. Keep the outlines, labels
and green marker outside the regions.

With rolling shutter, the camera reads different rows of its sensor at
slightly different times. Line up the targets along the phone's long edge
so both fall on the same sensor rows.

- **Horizontal** places the targets side by side. Film in landscape and
  keep both targets level. Prefer this setup for accuracy checks.
- **Vertical** stacks the response above the input. Film in portrait and
  align their centers vertically. Display scanout can still introduce a
  timing difference between the top and bottom targets.

Set the app's Actuation Point to match the page when analyzing the Recording.
Use the displayed **Expected latency** for the measured rate. **Last callback
delay** shows the time between the browser callbacks for the crossing and
the response. Neither value establishes when the pixels actually changed
or a physical switch actuated. A missed refresh cancels the cycle and
returns both rectangles to Rest. Discard that cycle from accuracy checks.

For a [filmed timing check](Fixtures/real/optical-timing.md#next-filming-checks),
choose **1 step**, **Key 50%**, **Horizontal** and a delay of **0**.
Enable **Frame counter**. Its number advances on every animation callback.
Zero marks the Input crossing and the Response lights at the selected
number. Film the counter between the two regions. Use **Swap targets** to
check for position-dependent timing, then repeat at **5** and **10** frames.
Keep the targets on the same display and camera rows in both arrangements.

**Export timing CSV** saves one row per cycle since the page opened.
Times are in milliseconds on the page's animation clock. Each row gives
the settings, both callback timestamps, their difference and the cycle
outcome. Use complete cycles for comparisons. Unfinished events have blank
timestamps. Pausing or changing settings keeps earlier rows. Reloading
the page clears the log.

For interactive testing, choose **Input test**. Select the full target or
a top, middle or bottom band. Use **Full screen** in the header to enlarge
the page. Choose **Start test** and press a key, click inside the target or
press a gamepad button. The target stays white until all inputs are released.
The controls stay visible. Choose **Stop test** or press Escape to stop.
Pointer lock may take the first Escape. Losing focus or disconnecting a
gamepad stops the test. Gamepad presses can wait until the next animation
callback, adding delay. A short tap between polls can be missed.

The browser counts completed presses and shows the last hold, average hold
and rest before the last press. Overlapping inputs count as one hold.
Stopping discards an unfinished hold and keeps the totals until **Reset
stats** or a page reload. To measure latency, film the physical input and
the changing target together in LagCapture.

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
- [Real Calibration Pattern recordings](Fixtures/real/README.md) require zero
  extra or rejected Presses, absolute bias within one frame and at least 90%
  interval coverage. The standard suite skips this test when no iPhone movies
  are present. Use `make test-calibration` to require gap-free iPhone recordings.
