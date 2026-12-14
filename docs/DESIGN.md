# LagCapture: Input Lag Tester, design

LagCapture measures end-to-end input-to-photon latency: the time from the moment an input device registers a button press to the moment the display visibly reacts. The iPhone camera films both at up to 240 fps. All processing and storage stay on the iPhone.

Terms in **bold** are defined in [GLOSSARY.md](../GLOSSARY.md). The reasons behind the larger decisions are in [docs/adr](adr/).

## How a measurement works

### Regions and settings
- Each run has one **Input Region** over the button and one **Response Region** on the screen. Store their placement method and rectangles in encoded pixels. Manual placement remains available at all times during framing.
- **Auto-detect** scans up to eight seconds from the import or reprocessing scrubber, or the live preview before Lock. Sample a reduced luma grid at up to 65 Hz. Find repeated bright steps on the display and a separate change that consistently precedes them. Prefer a whole filling bar for calibration and a stable moving edge for physical buttons. Keep the two regions fixed during Analysis.
- Check placement after two seconds and every half second thereafter. Large paired changes can finish after two repetitions. For motion, require at least three responses and confirm that adding the latest press preserves at least 75% of the moving patch. For tiny or ambiguous targets, use the full scan. In Live, repeat visual press and release prompts, with tones when Guide is on. Cancel, camera suspension and unsuccessful searches preserve the prior boxes.
- Let users cancel, undo or adjust a suggestion. Leave the existing boxes intact on failure. No preview movie is written. Compute all event times in a separate pass over the original frames.
- Each region has its own **Sensitivity**, because a moving key and a changing screen look very different.

### Presses and Input Events
- **Press Protocol:** the live guide starts with 750 ms of **Rest** and cues a 500 ms **Hold**, about 48 Presses per minute. Adjust the cadence to fit custom timing limits. By default, accept a **Hold** of 100 ms–2 s and a **Rest** of at least 400 ms.
- **Progress:** for each frame, the Input Region is compared pixel by pixel with a Rest reference image and a Hold reference image, giving a value from 0 (Rest) to 1 (Hold). Comparing whole images, not average brightness, still detects a key that moves without changing the region's average brightness.
- **Input Event:** the first crossing of the **Actuation Point**. Interpolate continuous Progress between neighboring timestamps. For a single jump from Rest to Hold, use the bracket midpoint. Presets: mouse and gamepad buttons 90% (noise means 100% is never reliably reached), mechanical keys 50%, or a custom value ([ADR 0003](adr/0003-input-event-at-actuation-point-via-press-protocol.md)).
- The Actuation Point is an assumption about the device. Results are described as *estimated from actuation*, and each Measurement also stores its **Travel Range**: the Latency if the button registered at the very start or the very end of Travel.

### Response Events and outcomes
- **Response Event:** the first confirmed change from rest in the Response Region after the start of Travel. Use the midpoint between the preceding frame and the first changed frame. Keep the latter frame for navigation. A weak change needs a second consecutive sample above threshold. A change at least twice the threshold can last a single frame. The search window ends 500 ms after the Input Event, or at the start of the next Press if that comes first.
- Every Press has exactly one **Press Outcome**:
  - **Measurement:** the Response Event follows the Input Event within the window.
  - **Rejected Press:** the Press doesn't fit the protocol, or its Rest and Hold images differ too little to measure ("too little contrast"). Stored with the reason. No other method is tried.
  - **Early Response:** the Response Event comes during Travel but before the Input Event. This usually means the Actuation Point is set too late.
  - **Missed Response:** no Response Event within the window.
- The count of each outcome is shown. A warning appears when Early and Missed Responses together exceed 5% of all Presses, because leaving them out skews the results (with a late Actuation Point, the excluded Early Responses are mostly the fast ones).
- Flag Presses with unstable Response baselines. Show measured Rest noise alongside sensitivity guidance, including on imports. Keep Sensitivity under user control.
- Releases are ignored.

### Uncertainty and dropped frames
- **Uncertainty Interval:** if the Input Event lies within [I₀, I₁] and the Response Event within [R₀, R₁], Latency lies within [R₀ − I₁, R₁ − I₀]. Each bracket is at least the frame interval around the crossing, widened by any Dropped Frame. The interval covers frame sampling only. Systematic errors, such as a wrong Actuation Point or rolling shutter, are reported separately (Travel Range, region height warning).
- **Dropped Frame:** a gap between two consecutive frames longer than 1.5× the nominal frame period. Drops reported by the camera are stored separately from gaps found in the Recording.
- **Flagged Measurement:** a Measurement with a Dropped Frame anywhere between the start of Travel and its Response Event.
- **Rolling shutter** (the camera reads sensor rows top to bottom over a few ms) isn't corrected in v1. Region positions are stored so a correction can be applied later, and the app warns when the two regions sit at very different heights in the frame.

### Statistics
- Min, max, mean, median, P95 (linear interpolation, "type 7") and **Jitter** (sample standard deviation, n − 1), computed from Measurements that aren't excluded.
- Flagged Measurements are included. A second line shows median and P95 without them.
- With 0 Measurements, no statistics are shown. With 1, Jitter is not shown.

### Input Kind
- **Input Kind** is part of the run format, but only `button` is implemented. A joystick can reuse the button detector, with the deadzone as its Actuation Point. Mouse movement needs a new detector that finds the first frame of movement.

### Detector revisions and recovery
- Algorithm 6 keeps strictly rising subthreshold samples at every Actuation Point. A flat or falling signal clears the approach history. Interpolate from the preceding sample even when the crossing happens after confirmation. Keep the same memory limits and preserve earlier revisions for review.
- Algorithm 5 retains rising Input samples below the motion threshold for Actuation Points below 50%. Limit this history to 64 samples and 8 MiB. Include the recovered Travel in Response search, gap flags and frame review.
- Algorithm 4 stores the median observed luma change with each suggested region. With base threshold B = 18 − 16 × Sensitivity and contrast C, use max(B, C × min(0.35, B / 32)). Editing a rectangle clears its contrast. Tolerate small brightness shifts during Hold, avoid adopting a drifting Hold as Rest, and refresh the resting image once after release settles.
- Algorithm 3 uses the same midpoint convention for manual events and detected steps, including gaps. Frame zero has no earlier observation and keeps its timestamp. Preserve the full sampling brackets. The algorithm version identifies detector behavior independently of settings such as flicker reduction.
- Keep saved measurements unchanged on open. Show when a run uses older timing and require explicit Reprocess to upgrade. Warn when comparing different revisions.
- Clamp flicker-adjusted samples to the 8-bit range. Keep a fixed Rest during normal detection so slow motion remains visible. After a failed return from Hold, reject an ambiguous Press and establish a new stable Rest. Preserve the original Hold duration for slow-motion suggestions.
- Validate latency against independently phased synthetic Presses and physical recordings. The synthetic mean error target is below one tenth of a frame at every supported rate. Report sampling interval coverage separately.

## Modes and data

### Live Mode
- Offer every supported combination of 720p or 1080p and 240, 120 or 60 fps. Start each new run at 720p and 240 fps when available. Fall back to the fastest available rate, preferring 720p at equal rates. Keep the selected format while resuming the same setup. The frame duration is fixed. Video stabilization is off, because it warps and crops the image and moves the regions.
- An explicit Lock step meters the scene, then keeps exposure, focus and white balance fixed for the whole run. The exposure time aims well below one frame period, to reduce motion blur, and never exceeds it.
- A **Setup Check** runs right after Lock. It measures each region's resting noise, flicker (for example PWM backlight dimming), contrast and clipped highlights, and warns about problems. It doesn't block recording, and its results are saved in the run.
- Allow the camera to deliver late frames. Offer each frame to the HEVC writer before reading its brightness pixels. On writer rejection count the stall and skip the active preview for that frame. The preview copies only the region samples, keeps no camera buffers and drops its oldest pending sample when its eight-sample queue fills. Keep camera drops, writer stalls, preview drops and gaps in the saved movie separate.
- Live numbers are a **Live Preview**. When recording stops, the app analyzes the **Recording** again to produce the final numbers. The preview can differ slightly from the final result, because the final analysis reads compressed frames ([ADR 0001](adr/0001-recording-is-the-source-of-truth.md)).

### Replay Mode
- Import a video from Files or Photos. The video is copied into the run. Clips below 60 fps get a warning.
- Read frame timestamps from the file. Store the **Timing Source** as live camera, Photos resource or file. PhotoKit provides the original resource. Label its timing unverified until the capture timeline can be independently established.
- A slow-motion clip exported as an ordinary video looks like a normal 30 fps file, and nothing in the file says it was slowed down. When most Holds cluster within 20% of two, four or eight seconds, offer a **Time Scale** correction or keep file timing. Account for both the 500 ms guide and one-second calibration. Four-second Holds allow either 4× or 8× slowdown. The Time Scale is stored in the Detection Settings and shown on the run.

### Storage ([ADR 0002](adr/0002-test-runs-are-folder-packages.md))
- Each **Test Run** is a folder named like `20261213T143052Z-7f3a.lagrun/`, containing `recording.mov` and a versioned `run.json`.
- The folder name is an ISO 8601 UTC timestamp (it sorts correctly as text) plus a random suffix, and it never changes.
- Live runs use the recording start time, including on retry. Imported runs are named by import time. The video's original recording date is stored in a separate field.
- `run.json` stores the format version and the analysis algorithm version. It is written to a temporary file and then moved into place, so an interrupted save never leaves a half-written file.
- The Recording is always kept, and the library shows each run's size. Deleting a run deletes its whole folder.

### Run information
- Title, description and an optional **Expected Latency**.
- If the title is blank, show **Live run** or **Imported video**. Show the date separately in Runs, Review and the list of unnamed runs in Compare. Keep the saved title blank.
- Details recorded automatically: date, device, capture format, fps, locked camera values, orientation, stabilization state, Setup Check results, Timing Source and app version.

### Reprocessing
- Reprocess uses the current algorithm and selected **Detection Settings**. Ask for confirmation and clear **Corrections** only after successful replacement.

### Recovery and review performance
- Open live Run details at the same medium sheet height as Settings, with expansion available. Wait for a field tap before showing the keyboard. Pause the preview while editing and restore setup afterwards. Persist a live capture manifest alongside the temporary movie so launch can offer recovery or discard. Preserve start time, setup and original format on retry. Protect finalization when backgrounded. Never resume recording automatically.
- Report unreadable packages in the library without removing them. Keep recording, writer and preview drop counts distinct. A bounded writer buffer must demonstrate improved throughput on hardware before adoption.
- Cache only derived frame signals and crossings on disk. Check movie identity, settings, regions, frame count and algorithm revision. Fall back to the original Recording if the cache cannot be used. Keep decoded images in a bounded memory cache.
- Keep a baseline before the first edit and group related Corrections for persistent undo and redo. Reset restores the baseline after confirmation. Record the resolved events when accepting a Press. Rebuild legacy corrections with their original detector rules. A successful Reprocess replaces the baseline and clears history. Preserve older edits if their original baseline is unavailable.

## Screens

- **Home:** the Runs library, newest first, showing title, date, sample count and median for each run. Offer New Live Run, Import Video and Select. Use native list selection with a count, Select All, Deselect All and Cancel. The bottom toolbar offers Compare for 2–6 runs and Delete for any nonempty selection. Preserve tap order for Compare. Confirm the number of runs before deleting their saved copies and leave original imports alone. Show progress while analyzing and offer a labeled offline demo. The demo uses a bundled synthetic movie with preselected regions and a 50 ms delay. It becomes a saved run only after Analysis. No tabs.
- **Run setup:** Live, import and demo show Run details and Settings above the main action. Run details edits the title, description and expected latency. Settings shows the current Actuation Point and opens the same detection controls in all three modes. Imported videos also show the timing source and scale.
- **Live:**
  - Start in Fit so the entire camera image is visible between the controls. Offer Fill to extend the preview behind the controls. Both views use the same encoded regions and save the entire frame.
  - Drag and resize the regions on the camera preview, with pinch-to-zoom. Start each new run with centered regions, Response above Input in display coordinates. Keep the most recent non-demo run’s detection settings with live timing at 1×. Preserve adjusted regions when changing format or resuming the same setup.
  - The preview follows the interface orientation. The movie stores its starting orientation as a track transform. Regions remain in unrotated sensor coordinates.
  - After Lock, replace Settings with the read-only Setup Check.
  - During recording, Reset asks for confirmation before discarding the current take. Restart immediately with a new movie, clock, guide cadence and Press detector. Keep the camera session, lock, Setup Check, regions and settings. Only Stop sends a take to Replay.
  - A live signal meter for each region with its detection threshold. Optional flicker reduction estimates common brightness changes outside the two regions for preview, Replay and frame review. It defaults to off and leaves the movie and Setup Check unchanged.
  - Setup Check warnings after Lock. When returning from the background, reopen the preview with the same settings and regions, and repeat Lock if it was active. Never restart recording automatically.
  - Show each Press Outcome with its reason. One Guide button controls visual prompts, press and release tones, and outcome sounds. The guide starts off. Schedule visual and audio cues from the same recording clock. Play cues through the media audio session at system media volume, including in Silent mode. Mix with other audio and deactivate the session when the guide stops.
- **Region editor for imported videos:** the same editor, shown on a paused frame you can scrub to. Place Input below Response in the displayed orientation by default.
- **Review:**
  - Stats header: median, P95, min, max, mean, Jitter (σ), the unflagged median and P95, the count of each Press Outcome, the number of Flagged Measurements, and the typical Uncertainty Interval.
  - When Expected Latency is set: bias (mean error), the share of Uncertainty Intervals that contain the expected value, and the worst error.
  - Latency over time with uncertainty bars and Travel Range, with flagged and excluded Measurements marked, plus a histogram.
  - The frame player displays region outlines and event markers. One timeline plots Input and Response on a shared brightness scale with their Sensitivity thresholds. Keep the playhead centered even at the ends. Drag left to advance and right to rewind, pinch to zoom around the playhead, and snap to the nearest frame on release. The detector still uses Progress internally.
  - Corrections in the player: move, delete or add an event, change a pairing, accept a Rejected Press, exclude a Measurement. Accepting a Rejected Press that has no usable Hold requires choosing the Input Event frame by hand.
  - Add Input or Response at the current frame with one tap. Automatically pair compatible unmatched events within the search window. Confirm the new frame when moving an event. Offer Undo, Redo and Reset across launches.
  - Open frame review directly from a Press or latency chart point. Offer accessible single-frame adjustment, slower and faster playback controls around Play, and previous and next Press navigation below the timeline. Show the algorithm revision and a Detection Settings editor with Reprocess.
- **Compare:** 2–6 runs, with an overlaid cumulative distribution (CDF) chart, individual sample dots, a box plot per run, and a side-by-side stats table showing each run's median difference from the first selected run.
- **Original video export:** Review and Compare offer the saved movie files through the share sheet, without overlays or re-encoding.
- **CSV export:**
  - One row per Press, with every Press Outcome included.
  - Columns: `run_id, run_title, expected_latency_ms, press_index, input_kind, outcome, reason, input_event_s, response_event_s, latency_ms, lower_ms, upper_ms, travel_range_lower_ms, travel_range_upper_ms, flagged, excluded, travel_ms, hold_ms`. Empty cells where a value doesn't apply.
  - Times are in seconds from the start of the Recording, after the Time Scale is applied.
  - Exporting from Compare writes all selected runs into one file.
  - Shared through the system share sheet. Nothing is sent anywhere automatically.

## Stimulus Page

`stimulus/index.html` is a single offline file with no dependencies, opened on the machine under test. It has two modes.

### Input mode
- Keep the controls and stats visible while the test runs. A key, mouse button over the target or gamepad button lights the target until all inputs are released. Keep page controls and keyboard navigation usable.
- The target can light entirely or show a horizontal band at the top, middle or bottom. Preview the selected area before starting. The header offers fullscreen for both modes. Pointer lock is optional.
- Stop on Escape, Stop test, mode change, focus loss or gamepad disconnect. Explain interruptions. Poll gamepads once per animation callback and warn that short taps can be missed.
- Count a hold from the first press until the last release. Show completed presses, the last input source, last and mean hold time, and the preceding rest. Preserve totals until reset or reload. Exclude interrupted holds and gaps across stops. These are browser observations. Optical latency requires the camera.

### Calibration Pattern
- A self-running pattern that follows the Press Protocol (1 s press, 1 s pause) with no input needed.
- A **fake button rectangle** shows a bar filling over a set number of refresh frames. Reserve at least 100 ms for the full Hold, counting the first full refresh.
- Center the two adjacent fill levels around the chosen crossing where possible. Avoid resting exactly on the threshold for a whole refresh. A **response rectangle** turns white a set number of refresh frames after the bar crosses a chosen fraction.
- Adjust delay in whole refresh frames (also shown in ms), Travel duration, crossing fraction (matching the app's Actuation Point) and Response position.
- Horizontal places the targets side by side for landscape filming. Vertical stacks Response above Input for portrait filming. Explain how aligning the targets along the same sensor rows reduces rolling shutter error. Prefer Horizontal for accuracy because vertically separated targets may refresh at different times on the display.
- The page estimates Expected Latency from the measured refresh rate and requested delay. It marks cycles with missed browser callbacks. Actual presentation and pixel transitions can vary even when the browser reports no missed callbacks. Check the visible transitions independently.
- Draw both targets in a single SVG. With one step of Travel, change only the two fill colors. Swap targets to test spatial skew. An optional counter advances every callback through Rest and Hold, with zero at the Input crossing.
- Show the latest interval between the Input and Response callbacks separately from Expected Latency. Keep a local log for the lifetime of the page and export it as CSV on request, preserving settings, callback timestamps, missed refreshes and cycle outcomes. Recheck the rate after sustained cadence changes.
- What it can't check: whether the Actuation Point matches a real button.

## Build and test

### Stack and code layout
- iPhone only, iOS 27+, English only. Swift 6 with strict concurrency, SwiftUI with `@Observable`, Swift Charts, Accelerate/vImage (brightness channel only), AVFoundation and PhotoKit. No third-party runtime dependencies.
- **Capture:** `AVCaptureVideoDataOutput` in 420 YUV feeds both the analyzer and an `AVAssetWriter` (HEVC). Frame times come from each sample buffer's presentation timestamp.
- **Frame sources:** the camera, `AVAssetReader` for files, and a synthetic generator for tests. Each delivers frames as an `AsyncSequence` with timestamps and frame numbers, so results never depend on playback or processing speed.
- **Frame-accurate player:** `AVPlayer` for normal playback, and frames decoded with `AVAssetReader` for single-frame steps.
- **Code layout:** `LagCaptureKit` is a Swift package that builds for both iOS and macOS. It has a platform-neutral core (frame-source protocol, detection, pairing, statistics, run format, CSV), platform adapters (camera, Photos), the synthetic video generator, and the `lagcapture` CLI (`lagcapture analyze <video> --regions …`). The iOS app is a thin layer on top and is tested on the simulator with recordings injected in place of the camera.

### Tests
- Swift Testing.
- **Synthetic videos:** the generator first simulates each Press over continuous time (button travel, actuation, display response), then renders frames from it. It covers seeded sensor noise, uneven travel, the finger covering the key, exposure blur, rolling shutter, compression, PWM flicker, missing responses, dropped frames, uneven frame timing, slowed-down exports, and different frame phases relative to events. This keeps it from simply reproducing what the detector assumes. Fixtures exist at 60, 120 and 240 fps.
- Tests check bias, false detections, rejection rates, and whether Uncertainty Intervals contain the true Latency as often as they should.
- The generator also renders the Calibration Pattern, so a synthetic and a real fixture of the same pattern can be compared directly.
- **Real fixtures:** once the core works, a few iPhone recordings of the Calibration Pattern at several delays and refresh rates go into `Fixtures/real/`. Compare measurements with the programmed delay to check signed error and interval coverage.
- `make test` runs the core tests on the Mac, `make test-ios` runs the simulator tests, and `make fixtures` regenerates the synthetic videos.

### Build and signing
- Commit `ios/LagCapture.xcodeproj` and its shared `LagCapture` scheme. The app and UI test targets use folder-synchronized groups. Keep shared and target-specific settings in `ios/Config/` and link the local `ios/LagCaptureKit` Swift package.
- Xcode Cloud builds the checked-in project directly from a clean clone.
- Pull requests get a build plus simulator tests. Pushes to `main` are archived with cloud-managed signing and uploaded to TestFlight internal testing.
- Linking the repository and creating the workflows in App Store Connect is a manual step for the account owner.

### First milestone checks
These assumptions need a real device or a real CI run, and are checked first:
- Xcode Cloud builds and archives the shared scheme from a clean clone.
- 1080p at 240 fps sustains recording to HEVC with live analysis on the target iPhone, without frame drops or thermal throttling over several minutes.
- PhotoKit returns the original 240 fps track, with real capture timestamps, for Camera app slow-motion clips, including edited and iCloud-only ones.

## Later phases

- Tracking regions that move during a run.
- Movement input kinds: joystick and mouse movement (see Input Kind above), optionally with direction matching through optical flow.
- Several region pairs per run.
- Correcting for rolling shutter, using the stored region positions.
- Sub-frame interpolation of the Response Event from the brightness ramp.
- Hardware ground truth for the Actuation Point: an LED on the switch contacts, or a microcontroller that sends a key press and lights an LED at the same moment.
