# LagCapture v1 build plan

Start with a small iPhone app that can record, inspect timestamps and run in
Xcode Cloud. Use it to test the three assumptions that could change the design.
Then get one known-delay Recording all the way through the Mac CLI and iPhone
Review. Build Live Mode on that same Analysis so the final numbers always come
from the saved Recording.

[Design](DESIGN.md) defines v1. Use the [glossary](../GLOSSARY.md) for Swift
types, tests and UI copy. Keep the decisions about the [Recording](adr/0001-recording-is-the-source-of-truth.md),
[Test Run folders](adr/0002-test-runs-are-folder-packages.md) and
[Actuation Point](adr/0003-input-event-at-actuation-point-via-press-protocol.md).

## Project layout

The [checked-in project](DESIGN.md#build-and-signing) follows the sibling
`satvis/ios` layout. Folder-synchronized targets pick up Swift files added on
disk. Changes to targets, linked package products or build phases belong in
the project. Keep the shared scheme under version control.

```text
Makefile                         # Commands run from the repository root
Fixtures/
  synthetic/                     # Regenerated from seeds and scenarios
  real/                          # Small, versioned iPhone Recordings and expectations
stimulus/index.html              # Standalone offline Stimulus Page
ios/
  LagCapture.xcodeproj/          # Shared LagCapture scheme
  Config/
    Project.xcconfig
    App.xcconfig
    UITests.xcconfig
  LagCapture/                    # SwiftUI views, @Observable models, app entry point
  LagCaptureUITests/             # Simulator flows with injected Recordings
  LagCaptureKit/
    Package.swift
    Sources/
      LagCaptureCore/            # Frame source, Analysis, Test Runs, statistics, CSV
      LagCaptureMedia/           # Reader, writer, camera, Photos, frame stepping
      LagCaptureFixtures/        # Continuous-time simulator and rendering
      lagcapture/                # Mac CLI
    Tests/
```

Keep the app iPhone-only, iOS 27+, English, Swift 6 with strict concurrency.
Keep UI state on the main actor and media work off it. Use Swift Charts and
Apple frameworks only. Build the package on iOS and macOS, with camera and
Photos code isolated where platform support differs. Media and Fixtures depend
on Core. The app links Core and Media. The CLI and tests can also use Fixtures.
Bundle only the short calibration demo in Release. Keep the simulated camera,
test launch options and remaining test data in Debug.

## 1. Prove capture, import and signing

The [diagnostic app and verification steps](../README.md) cover the camera
and Photos checks below. Leave those checks open until tested on an iPhone.

- [x] Create the project, package, shared scheme and a minimal app with a
  diagnostic screen. Add camera and Photos permission descriptions. Put shared
  settings in `Project.xcconfig`, app identity and version in `App.xcconfig`,
  and the UI test host in `UITests.xcconfig`. Use LagCapture's own signing
  settings. Add a package test and a simulator launch test.
- [x] Add root commands. `make test` runs Swift Testing via
  `swift test --package-path ios/LagCaptureKit`. `make test-ios` runs the
  shared scheme's UI tests with an overridable simulator destination.
  `make build` builds the simulator app. Add `make fixtures` in step 2.
- [ ] Have the account owner link the repository and configure Xcode Cloud
  in App Store Connect. Build and test pull requests on the simulator. Archive
  pushes to `main` with cloud-managed signing for internal TestFlight.
  Verify the shared scheme works from a clean clone without local setup.
- [ ] On the target iPhone, feed the same 420 YUV samples from one
  `AVCaptureVideoDataOutput` to an HEVC `AVAssetWriter` and a representative
  two-region luma calculation. Set fixed
  1080p/240 fps and disable stabilization. Log callback times, writer stalls,
  camera drop reports and thermal state. Read back the movie and inspect gaps
  between presentation timestamps independently.
- [ ] Import known Camera app slow-motion videos through PhotoKit. Compare
  original, edited and iCloud-only cases against the original 240 fps timeline.
  Check duration and timestamp spacing across the slowed section. Only label
  data as a Photos original when that timing is verified.

**Exit check.** Record the clean-clone build and archive results, iPhone model,
format, duration, drop counts, thermal state and Photos timing results. Require
several minutes at 1080p/240 without drops or throttling. If a check fails,
isolate the cause before promising that format or timing source. Repeat the
capture check with the complete Live Preview in step 5. Mac work can proceed
while device and account access are pending.

## 2. Establish independent timing references

- [x] Define a frame source as an `AsyncSequence` of numbered, timestamped
  frames carrying the region data needed by Analysis. Use presentation
  timestamps relative to the Recording's start. Preserve raw timestamps for
  seeking. Apply Time Scale once when deriving measurement times, including
  the nominal period used to detect gaps. Test nonzero starts, irregular
  spacing and different processing speeds.
- [x] Simulate Presses in continuous time first, then sample and render at
  60, 120 and 240 fps. Save each seed, region placement, true event times
  and Expected Latency independently of detection. Have `make fixtures`
  regenerate synthetic videos without touching real ones.
- [x] Build the offline Calibration Pattern. Measure refresh rate, animate
  Travel and Hold, schedule the response in refresh frames from the chosen
  crossing, and display the resulting milliseconds. Allow changes to Travel,
  crossing fraction, delay and rectangle height. Count missed refreshes and
  mark affected cycles. Render the same pattern in the generator.

**Exit checks**

- [x] Verify the rendered crossing and response frame numbers against the
  known delay before running the detector. See [Timing references](../README.md#timing-references).
- [ ] Film the side-by-side pattern at equal height for accuracy tests.
  Keep height offsets as separate experiments. The pattern cannot validate
  a real switch's Actuation Point.

## 3. Measure a Recording from the CLI

- [x] Feed synthetic frames and `AVAssetReader` output through the same
  Analysis. Use Accelerate/vImage on the brightness channel. Copy the Input
  Region during Travel so that once the Hold reference exists, Progress can
  be computed pixel by pixel against both Rest and Hold. Test a moving key
  with unchanged mean brightness.
- [x] Recognize Rest, Travel, Hold and Release. Require Rest ≥400 ms and
  Hold 100 ms–2 s. Reject invalid or low-contrast Presses with a reason.
  Interpolate continuous Progress at 90%, 50% or a custom Actuation Point.
  For a single Rest-to-Hold jump, use the midpoint as specified in milestone 7.
  Store Travel Range and ignore releases as inputs.
- [x] Search for the first confirmed Response change from Travel start until
  the earlier of the next Press or 500 ms after the Input Event. Assign
  exactly one Press Outcome. Test early, missed, rejected and measured
  cases, including adjacent Presses and end of file.
- [x] Compute the Uncertainty Interval as `[R₀ − I₁, R₁ − I₀]` from the
  actual bracketing timestamps. Detect gaps over 1.5 nominal periods, widen
  affected brackets and flag Measurements with any gap from Travel start
  through response. Keep camera drop reports separate.
- [x] Implement `lagcapture analyze <video> --regions …`. Report Presses,
  outcomes and the [specified statistics](DESIGN.md#statistics). Test exclusions,
  summaries with and without flagged Measurements, type 7 P95, sample Jitter, empty and
  single-Measurement runs, and the warning when Early plus Missed Responses
  exceed 5% of all Presses.
- [x] Check the visible transitions in two iPhone recordings at five and ten
  refreshes against independent patch samples. Compare to the synthetic
  pattern and record the [programmed-delay discrepancies](../Fixtures/real/README.md#recorded-calibration-edges).
- [ ] Commit a small set of gap-free Calibration Pattern Recordings under
  `Fixtures/real/` with settings and Expected Latency at several delays and
  refresh rates. Compare against the corresponding synthetic scenarios and
  include both in `make test`.

**Exit checks**

- [x] Verify identical events and statistics at two processing speeds. Cover
  uneven Travel at different frame phases, finger occlusion, exposure blur,
  rolling shutter, HEVC compression, PWM, missing responses, gaps, irregular
  timing and slowed exports. Track bias, false detections, rejection rate and
  interval coverage against the [regression limits](../README.md#accuracy-checks).
- [ ] Apply those limits to [real recordings](../Fixtures/real/README.md)
  before tuning the detector on iPhone data.

## 4. Analyze an imported Recording on iPhone

- [x] Store each Test Run under its immutable UTC timestamp and random suffix
  in `<id>.lagrun/`. Copy the Recording into `recording.mov` and atomically
  replace `run.json` via a temporary file. Persist format and algorithm versions,
  creation and original dates, metadata, Detection Settings, events, outcomes
  and Corrections. Test interrupted writes, incomplete imports and relaunch.
- [x] Build Home as a newest-first folder scan with title, date, size,
  Measurement count and median. Support title, description, Expected Latency,
  whole-run deletion, New Live Run and import. Use a single navigation stack.
- [x] Import from Files and Photos, retaining Timing Source. Warn below
  60 fps. Check both guide cadences when suggesting a Time Scale for a
  4× or 8× slowdown. Show and persist the user's choice.
- [x] Share one draggable, resizable region editor between a scrubbable
  paused frame and the live preview. Store a list with placement method, role,
  frame coordinates and independent Sensitivity. Verify orientation, crop and
  zoom mapping. Start with one manually placed pair and `button`.
- [x] Show the final Analysis in Review with outcome counts, flagged count,
  statistics, typical Uncertainty Interval and the “estimated from actuation”
  label. With Expected Latency, add bias, interval coverage and worst error.

**Exit check.** The [simulator tests](../ios/LagCaptureUITests/LaunchTests.swift)
import the bundled calibration Recording, move a region, analyze, edit Expected
Latency, relaunch and reopen the run. The first Input and Response times
(1031.25 and 1081.25 ms) and median (50.00 ms) match the CLI. A cancelled
import leaves the library empty after relaunch. The
[package tests](../ios/LagCaptureKit/Tests/LagCaptureKitTests/RunStoreTests.swift)
also check interrupted writes and mapping through rotation, mirroring, crop
and zoom. Camera and original Photos timing still need the hardware checks
in milestone 1.

## 5. Complete Live Mode

- [x] Offer supported 240/120/60 fps formats at 720p and 1080p. Prefer
  720p at the fastest rate for every new run. Center Response above Input
  and carry over detection settings. Preserve the format and regions when
  resuming the same setup. Add pinch zoom and signal meters. Lock exposure, focus and white balance after metering.
  Aim for exposure well below one frame period and cap it at that period.
- [x] Run the nonblocking Setup Check for noise, flicker, contrast and
  clipping. Warn about an unstable Response Region and large differences in
  region height. Save the check and device, format, orientation, lock values,
  stabilization, Timing Source and app version.
- [x] Reduce regions in the capture callback and pass only owned data to a
  bounded Live Preview queue. Never retain camera buffers for Analysis or
  wait for the UI. Show each Press Outcome with a reason when applicable
  and let users mute the sound. Add an optional visual guide and metronome
  with 750 ms of rest and 500 ms of holding by default. Keep the guide off
  until the user enables it.
- [x] On stop, finish writing, run the Replay Analysis and replace the
  Live Preview. Preserve the Recording if Analysis fails so the user can retry.

The [Live tests](../ios/LagCaptureKit/Tests/LagCaptureKitTests/LiveTests.swift)
exercise format fallback, bounded sampling, Setup Check warnings, live
pairing, stalled preview, retry and deterministic Replay. The simulator
runs Lock through Review with an injected calibration movie and restores
the selected Actuation Point after relaunch.

**Exit check on hardware remains open.** Follow the
[Live Mode checks](../README.md#setup-check-and-timing) on an iPhone.
Deliberately slow the Live Preview and verify the writer keeps up.
Reopening the Recording in Replay Mode must reproduce the final numbers
even when the preview differed.

## 6. Finish Review, Compare and sharing

- [x] Add a Latency timeline with uncertainty bars, Travel Range, flagged
  and excluded points, plus a histogram. Use `AVPlayer` for playback and
  `AVAssetReader` for exact frame reads. Align overlays, Press navigation,
  both signals and Sensitivity lines with the displayed frame. Support
  horizontal scrubbing, pinch zoom and adjustable playback speed.
- [x] Support adding, moving, deleting and pairing events, accepting Rejected
  Presses and excluding Measurements. Require manual Input Event selection
  without a usable Hold. Persist Corrections and refresh all summaries.
  Add a Detection Settings editor. Confirm Reprocess before discarding
  Corrections. Keep the previous Analysis intact on cancellation or failure.
- [x] Compare 2–6 runs in selection order with overlaid CDFs, box plots and
  median differences from the first run. Export the [exact CSV columns](DESIGN.md#screens)
  through the share sheet, one row per Press, empty cells where inapplicable,
  scaled seconds from Recording start and one combined file for Compare.
- [x] Finish the Stimulus Page's input mode. Track keyboard, mouse and gamepad
  inputs until all release. Add band positions, shortcut suppression where
  allowed, fullscreen and pointer lock offers, focus and disconnect warnings,
  and the gamepad polling delay notice.

The [Review tests](../ios/LagCaptureKit/Tests/LagCaptureKitTests/ReviewTests.swift)
check event edits, the minimum Hold boundary, exact frame reads from an 8×
slowdown, cancellation and failed Analysis. They compare CSV output for all
four outcomes, quoting, exclusions and selection order against fixed expectations.

The [simulator tests](../ios/LagCaptureUITests/LaunchTests.swift) jump between
Presses at frames 248 and 728, zoom and scrub from frame 260 to 261, and
play through frame 1199. They reopen an excluded Measurement after
relaunch and cancel a region change. Reprocessing with the 90% Actuation
Point clears the exclusion and changes the fixture median from 50 to 0.88 ms.
Compare uses the first selected run as its baseline and opens the share sheet.

The [page tests](../stimulus/calibration.test.mjs) simulate overlapping keys,
mouse and gamepad buttons, release, focus loss and disconnect. An offline
WebKit check also verified the top band, overlapping inputs and focus loss.
Physical gamepad and iPhone checks remain open.

## 7. Measurement correctness

- [x] Use actual timestamp brackets for step changes and manual events. Keep
  interpolation for continuous Travel. Preserve old results until Reprocess.
- [x] Center calibration transitions on the selected crossing in both the
  page and synthetic generator. Cover 50% and 90% through Analysis.
- [x] Clamp flicker correction and recover from a sustained change of Rest
  without losing slow Presses or slow-motion detection.
- [x] Check at least 100 moving-key Presses per rate with varied phase. Require
  absolute mean signed error below 0.1 frame at 60, 120 and 240 fps, at least
  90% sampling interval coverage and no extra or rejected Presses.
- [ ] Film both presets at multiple refresh rates on iPhone. Check the same
  delay across rates, including non-aligned camera and display clocks.

The synthetic sweep measured 384 Presses. Absolute mean signed error stayed
below 0.09 ms at each rate. Sampling intervals covered 375 of 384 delays.
All Presses were measured, with no extras. These results cover the generator
and detector. Physical timing still requires the filming check above.

## 8. Noise resilience

- [x] Test seeded sensor noise, isolated weak spikes, strong brief flashes
  and brightness shifts. Confirm weak changes without delaying their timestamps.
- [x] Warn on individual affected Presses. Give sensitivity guidance from
  measured Rest noise in live setup and on imported Recordings.
- [ ] Evaluate averaging stable references on high-ISO and fine-texture clips.
  Retain cumulative slow movement and verify bias before changing thresholds.

## 9. Recording reliability

- [x] Preserve start time and capture metadata across interruption and relaunch.
  Offer recovery or explicit discard, and report unreadable library folders.
- [x] Protect movie finalization when leaving the app. Retry analysis from
  the saved movie without requiring the original live screen.
- [ ] Stress the encoder on device. Compare a bounded writer queue against
  immediate append for frame loss, memory use, quality and thermal load.
  Check low storage, OS termination and a multi-minute 1080p/240 capture.

The package tests cover recovery from a valid movie and manifest, failed
Analysis, metadata retention and unreadable packages. An interrupted writer
can leave an unplayable movie. Verify this path on hardware before release.

## 10. Frame review and corrections

- [x] Cache disposable frame signals by movie identity and detector inputs.
  Rebuild missing or invalid data. Bound memory for recently viewed frames.
- [x] Jump from an outlier or Press to its exact event. Preserve explicit
  frame selection during edits and update only the affected library row.
- [x] Keep original automatic results and persistent Undo, Redo and Reset.
  Group one-tap pairing as a single edit. Verify relaunch and Reprocess.
- [x] Benchmark cold and warm opens and exact stepping on a two-minute
  240 fps movie. Cover reordered HEVC frames near keyframes.
- [ ] Repeat at 1080p on iPhone. Evaluate sequential decoding if adjacent
  seeks still stall.

A Mac Release benchmark repeated the 512 × 288 HEVC calibration clip 24 times
without re-encoding. Opening the 28,800-frame trace took 3.45 s cold and
0.11 s cached. Exact seeks across frames 10,000–10,119 took about 20 ms each.
The first pass exposed a missing frame before a keyframe. Starting the reader
eight samples earlier fixed it on both passes.

## 11. Usability and polish

- [x] Show analysis progress, detection thresholds on live meters and
  larger frame jumps. Add a dot plot beside the existing Compare views.
- [x] Offer an offline calibration demo without needing camera access.
- [x] Build the unsigned iPhone Release configuration and check that the
  bundled demo matches the calibration movie used in the simulator.
- [ ] Check small screens, landscape, large type, VoiceOver and a signed
  build on iPhone. Confirm the demo stays labeled and Live ignores its settings.

## Release checks

- [x] Run the Live Mode flow on the simulator with a Recording injected in
  place of the camera. Verify the saved measurements against Replay.
- [ ] Repeat Live Mode on hardware and check that only final Analysis is saved.
- [ ] From a clean checkout run `make fixtures`, `make test` and
  `make test-ios`. Verify a signed internal TestFlight build on an iPhone,
  including denied permissions, interrupted capture and low storage. Confirm
  all Analysis and storage stay on device and sharing requires user action.

Keep [later phases](DESIGN.md#later-phases) outside v1, including tracking,
additional Input Kinds, multiple region pairs, rolling-shutter correction,
brightness-ramp interpolation and hardware validation of actuation.
