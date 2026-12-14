# LagCapture

Run commands from the repository root with Xcode 27.2. Use `make help` for
targets, `make format` for Swift edits and `make check` for the CI checks.
Run `make test-ios` after changing app flows. CI compiles these UI tests.

- **App and UI tests** live in `ios/LagCapture` and `ios/LagCaptureUITests`.
  Xcode synchronizes these folders. Keep feature code together and put
  controls used by several screens in `Shared`. Edit build settings in
  `ios/Config`.
- **Measurement and storage** belong in `LagCaptureCore` inside
  `ios/LagCaptureKit`. `LagCaptureMedia` handles capture, decoding and replay.
  Before changing detection, corrections or persistence, read
  [the timing and compatibility rules](docs/DESIGN.md). The saved recording
  and its timestamps determine final results. Preserve old runs on reopen.
- **Tests and fixtures** use `LagCaptureFixtures` for shared synthetic inputs.
  See [testing](docs/TESTING.md) for calibration, the CLI and physical
  iPhone checks. Keep private recordings out of Git.
- **Demos, screenshots and releases** follow [the release guide](docs/RELEASE.md).
  After editing the demo generator, run `make demos`, `make test` and
  `make screenshots`. Commit the two bundled demo movies. Generated
  screenshots stay local.
