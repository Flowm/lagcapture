# Development and testing

Run these commands in `ios/` with Xcode 27.2, Node.js 24 and `jq`.
`make check` runs the same checks as CI. It verifies Swift formatting, runs
the offline listing, stimulus and package tests, then builds the unsigned
simulator app and UI tests. Use `make format` to apply the formatting rules.

Use `make test-kit` for package tests, `make test-ios` for UI tests or
`make test` for both. `make test-kit` builds with optimizations because
the video tests are slow in debug builds. To also run debug-only code and
assertions, run `swift test --package-path LagCaptureKit`. `make run`
launches LagCapture on an iPhone 18 Pro simulator by default. Select
another with `DEVICE` and `RUNTIME` or `UDID`.
Use `make logs` to stream the app’s log.

UI tests use an isolated library. The Debug camera always sends the whole
calibration movie to analysis, so use an iPhone to test capture throughput.

## Analyze a recording on the Mac

Generate the fixtures and check the 50 ms example.

```sh
make fixtures
swift run -c release --package-path LagCaptureKit lagcapture analyze \
  ../Fixtures/synthetic/calibration-240.mov --regions ../Fixtures/synthetic/calibration-240.json
LagCaptureKit/.build/release/lagcapture --help
```

For Auto-detect, replace the path after `--regions` with `auto --actuation mechanical`.
For manual placement, measure from the top left of the unrotated video.
Text output uses milliseconds. JSON uses seconds and zero-based frame numbers.
Each event points to the later frame in its [timing bracket](../../docs/DESIGN.md#statistics).

## iPhone checks

Use a signed Release build on a physical iPhone. In **Runs**, tap the life
preserver in the upper left to open **Support**, then tap **Diagnostics**.
Diagnostic recordings and Photos copies stay in
**Files → On My iPhone → LagCapture**. Remove them when finished.

1. **Throughput.** Record several minutes of motion at 1080p/240. Repeat in
   **New Live Run** with the preview active. Log device, OS, duration, measured
   rate, received and saved counts, camera drops, writer stalls, preview drops,
   movie gaps, slowest callback and peak thermal state. Look for matching
   counts, sustained frame rate, zero drops, stalls and gaps, and no throttling.
   At 240 fps, a gap exceeds 6.25 ms.
2. **Photos timing.** Use **Choose video** on a known 240 fps slow-motion
   recording, then its edited and iCloud-only versions. Compare frame counts,
   elapsed time, median and longest frame intervals with the original.
   Check the slowed section against known capture timing.
3. **Permissions and recovery.** Deny Camera and Photos access. Try the
   tutorial, demo and Files import. Check that demo settings stay separate
   from live capture. Test backgrounding, interruptions and low storage.
   Recover after relaunch and verify the original start time and settings.
4. **Review and accessibility.** Check the tutorial, editor and review on
   small screens, in landscape, with large text and with VoiceOver. Verify
   frame timestamps while scrubbing a long 1080p video twice, before and
   after the cache warms up.

### Diagnosing live capture

Camera drops precede delivery. Writer stalls count frames the encoder refused.
Preview drops can occur even with a complete movie. Only gaps in the saved
movie flag measurements.

In Debug, repeat a run with `-LAGCAPTURE_PREVIEW_DELAY_MS 25` to slow only
the preview. Compare counts and gaps with the undelayed run. Reanalyze the
same movie with identical regions and settings. Event times and statistics
should match the saved results.

In **New Live Run**, tap **Record** once. Check that the timer and Guide
wait for **Preparing camera…** to finish. Leave during preparation and
return. The preview should allow framing again without starting a recording.
Keep the button released for the first half second of recording. Check
that Reset starts a fresh take with the same lock and Stop opens Review.
Reset during the first half second and verify that the next take runs
Setup Check again.

Verify [Setup Check warnings](../LagCaptureKit/Sources/LagCaptureCore/LiveCapture.swift)
during recording and in Review under noisy or flickering light, low contrast
and clipped highlights. When several warnings appear, tap the counter to
read each one while recording. Test vertical separation and response
changes at threshold. Check high-ISO and finely textured recordings for
bias before changing detection thresholds.

For the [calibration check](../../Fixtures/real/README.md#portrait-calibration-with-different-starting-phases),
use 720p/240, one step, 50% actuation and ten frames of delay. Leave Guide
off. Run Auto-detect with the bars already lit and with them dark. Check
that Input covers the full bar and Response lies inside the other bar.
Both meters should drop when the bars go dark, including after camera lock.
Record from both phases and verify in frame review that Input and Response
mark the rising edges. Repeat in Horizontal and Vertical with Swap targets
on and off. Also check a physical button with unevenly spaced presses.

## Accuracy checks

Run `node --test ../stimulus/calibration.test.mjs` to test just the offline Stimulus Page.
The [regression tests](../LagCaptureKit/Tests/LagCaptureMediaTests/AnalysisRegressionTests.swift)
compare results at two processing speeds and set limits for bias, interval
coverage, false detections and rejections. Synthetic tests alone cannot
establish device accuracy.

Follow the [filming procedure](../../Fixtures/real/optical-timing.md#next-filming-checks)
with both actuation presets and multiple refresh rates. Keep targets on the
same display and camera rows. Browser callbacks cannot establish when pixels
changed or a switch registered.

Add [gap-free recordings and reference JSON](../../Fixtures/real/README.md)
and run `make test-calibration`. Require zero extra or rejected presses,
absolute bias within one camera frame and at least 90% interval coverage.
Without iPhone movies, `make test-kit` skips this check and `make test-calibration` fails.
