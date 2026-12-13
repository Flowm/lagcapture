# LagCapture: Input Lag Tester, design

LagCapture measures end-to-end input-to-photon latency: the time from the moment an input device registers a button press to the moment the display visibly reacts. The iPhone camera films both at up to 240 fps. All processing and storage stay on the iPhone.

Terms in **bold** are defined in [GLOSSARY.md](../GLOSSARY.md). The reasons behind the larger decisions are in [docs/adr](adr/).

## How a measurement works

- **Regions:** each run has one **Input Region** over the button and one **Response Region** on the screen, placed by hand. Regions are stored as a list that records how each was placed, so automatic detection and tracking can be added later.
- **Press Protocol:** the user holds the button about 1 s, then pauses about 1 s. A **Press** is accepted with a **Hold** of 100 ms–2 s and a **Rest** of at least 400 ms. That gives about 30 Measurements per minute.
- **Input Event:** the moment the Press reaches its **Actuation Point**, a fraction of the change from the Rest appearance to the Hold appearance, interpolated between frames. Presets: mouse and gamepad buttons 100%, mechanical keys 50%, or a custom value. Presses that do not fit the protocol become **Rejected Presses**, stored with the reason; a different method is never used for them ([ADR 0003](adr/0003-input-event-at-actuation-point-via-press-protocol.md)).
- **Response Event:** the first change from rest in the Response Region. The search starts at the beginning of **Travel** and ends after 500 ms or at the next Press, whichever comes first. A change before the Input Event is an **Early Response** and is left out of the statistics. v1 assumes the Response Region is still before it reacts, and warns when it is not.
- **Releases are ignored.** Only presses produce events.
- **Uncertainty:** each **Measurement** has a central value and an **Uncertainty Interval** of at least ±1 frame. A **Dropped Frame** next to either event makes it a **Flagged Measurement**. Flagged Measurements are included in the statistics, and their count is shown.
- **Rolling shutter** (the camera reads sensor rows top to bottom over a few ms) is not corrected in v1. Region positions are stored so a correction can be applied later, and the app warns when the two regions sit at very different heights in the frame.
- **Statistics:** min, max, mean, median, P95 (linear interpolation, "type 7"), and **Jitter**, which is the standard deviation.
- **Input Kind:** part of the run format, but only `button` is implemented. A joystick can reuse the button detector with the deadzone as its Actuation Point. Mouse movement needs a new detector that finds the first frame of movement.

## Modes and data

- **Live Mode:**
  - Choose 240, 120 or 60 fps at 1080p (720p where that is the only format at that rate).
  - An explicit Lock step meters the scene, then keeps exposure, focus and white balance fixed for the whole run. Exposure time is at most one frame period.
  - The same camera frames go to the live analyzer and to the recording writer.
  - Live numbers are a **Live Preview**. When recording stops, the app analyzes the **Recording** again to produce the final numbers ([ADR 0001](adr/0001-recording-is-the-source-of-truth.md)).
- **Replay Mode:** import a video from Files or Photos. Camera app slow-motion clips use their original 240 fps track with the real capture times. The video is copied into the run. Clips below 60 fps get a warning.
- **Storage** ([ADR 0002](adr/0002-test-runs-are-folder-packages.md)):
  - Each **Test Run** is a folder named like `20261213T143052Z-7f3a.lagrun/`, containing `recording.mov` and a versioned `run.json`.
  - The folder name is an ISO 8601 UTC timestamp (it sorts correctly as text) plus a random suffix, and it never changes.
  - Imported runs are named by import time. The video's original recording date is stored in a separate field.
  - The Recording is always kept, and the library shows each run's size. Deleting a run deletes its whole folder.
- **Run information:** title and description, plus details recorded automatically: date, device, capture format, fps, locked camera values and app version.
- **Reprocessing:** a new **Analysis** with changed **Detection Settings**. It asks for confirmation, then discards all **Corrections**.

## Screens

- **Home:** the Runs library, newest first, showing title, date, sample count and median for each run. Actions: New Live Run, Import Video, and selecting several runs to open Compare. No tabs.
- **Live:**
  - Drag and resize the regions on the camera preview, with pinch-to-zoom. The previous run's regions and settings are the starting point.
  - A live signal meter for each region.
  - ✓ or ✗ (with the reason) for each Press, on screen and as a sound. The sound can be muted.
  - An optional rhythm guide, off by default: an on-screen cue plus a metronome that alternates a 1 s press and a 1 s release.
- **Region editor for imported videos:** the same editor, shown on a paused frame you can scrub to.
- **Review:**
  - Stats header: median, P95, min, max, mean, Jitter (σ), count, number of Flagged Measurements, number of Rejected Presses, typical Uncertainty Interval.
  - Latency over time with uncertainty bars, with flagged and excluded Measurements marked, plus a histogram.
  - A frame-by-frame player: region outlines, event markers, and both region signals plotted below the video with the threshold and Actuation Point lines. Step one frame at a time or jump to the next event.
  - Corrections in the player: move, delete or add an event, accept a Rejected Press, exclude a Measurement.
  - A Detection Settings editor with Reprocess.
- **Compare:** 2–6 runs, with an overlaid cumulative distribution (CDF) chart, a box plot per run, and a side-by-side stats table showing each run's median difference from the first selected run.
- **CSV export:**
  - One row per Press, including Rejected Presses and Early Responses.
  - Columns: `run_id, run_title, press_index, input_kind, status, reason, input_event_s, response_event_s, latency_ms, lower_ms, upper_ms, flagged, excluded, travel_ms, hold_ms`.
  - Times are in seconds from the start of the Recording.
  - Exporting from Compare writes all selected runs into one file.
  - Shared through the system share sheet. Nothing is sent anywhere automatically.

## Stimulus Page

`stimulus/index.html` is a single offline file with no dependencies, opened on the machine under test.

- The screen is black and turns white the moment any key, mouse button or gamepad button is pressed. It turns black again when all inputs are released.
- Default browser actions (scrolling, the context menu, find) are blocked.
- A band mode limits the white area to a horizontal stripe at the top, middle or bottom of the screen.
- On first click the page offers fullscreen and pointer lock.
- Browsers only report gamepad input when the page polls for it once per display refresh, so gamepad latency on this page includes up to one extra refresh interval. The page says so.

## Build and test

- **Stack:** iPhone only, iOS 27+, English only. Swift 6 with strict concurrency, SwiftUI with `@Observable`, Swift Charts, Accelerate/vImage (brightness channel only), AVFoundation and PhotoKit. No third-party runtime dependencies.
- **Capture:** `AVCaptureVideoDataOutput` in 420 YUV feeds both the analyzer and an `AVAssetWriter` (HEVC). Frame times come from each sample buffer's presentation timestamp.
- **Frame sources:** the camera, `AVAssetReader` for files, and a synthetic generator for tests. Each delivers frames as an `AsyncSequence` with timestamps and frame numbers, so results never depend on playback or processing speed.
- **Frame-accurate player:** `AVPlayer` for normal playback, and frames decoded with `AVAssetReader` for single-frame steps.
- **Code layout:** `LagCaptureKit` is a Swift package that builds for both iOS and macOS. It contains the frame sources, detection, pairing, statistics, run format, CSV export, the synthetic video generator and the `lagcapture` CLI (`lagcapture analyze <video> --regions …`). The iOS app is a thin layer on top and is tested on the simulator with recordings injected in place of the camera.
- **Tests:**
  - Swift Testing.
  - Synthetic `.mov` files with known latencies at 60, 120 and 240 fps cover noise, slow brightness ramps, PWM flicker, dropped frames and uneven frame timing.
  - Once the core works, about 5 real slow-motion clips (mouse, keyboard and gamepad against the Stimulus Page) go into `Fixtures/real/`. They are labeled by hand frame by frame and become regression tests, with a tolerance of ±1 frame.
  - `make test` runs the core tests on the Mac, `make test-ios` runs the simulator tests, and `make fixtures` regenerates the synthetic videos.
- **Build and signing:**
  - XcodeGen builds the Xcode project from `project.yml`. The generated project is not committed.
  - Xcode Cloud runs `ci_scripts/ci_post_clone.sh`, which installs XcodeGen with Homebrew and generates the project.
  - Pull requests get a build plus simulator tests. Pushes to `main` are archived with cloud-managed signing and uploaded to TestFlight internal testing.
  - Linking the repository and creating the workflows in App Store Connect is a manual step for the account owner.

## Later phases

- Automatic detection and tracking of regions.
- Movement input kinds: joystick and mouse movement (see Input Kind above), optionally with direction matching through optical flow.
- Several region pairs per run.
- Correcting for rolling shutter, using the stored region positions.
- Sub-frame interpolation of the Response Event from the brightness ramp.
