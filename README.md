# LagCapture

Measure input latency with an iPhone. Film a button and the screen in one
shot or import a high-speed video. LagCapture estimates the time from each
press to the screen’s response in milliseconds. Check it frame by frame.

Choose **Start tutorial** in an empty library to try the Game Mode demo
without camera or Photos access. Tap **?** in **Runs** for support,
troubleshooting or another look at the tutorial.
For a real measurement, open the [offline Stimulus Page](stimulus/index.html)
on the display and choose **Input test → Start test**.

Video shows button travel. The point where the switch registers is an
estimate. At 240 fps, frames are about 4.17 ms apart. Check the sampling
intervals and flagged gaps before drawing conclusions from small differences.

Runs stay on your iPhone. Imported videos can include audio and location
metadata that travel with the original if you share it.

## Development

Open `ios/LagCapture.xcodeproj` in Xcode 27.2 and select **LagCapture**.
The app targets iOS 27. Run `make help` for commands, `make check` for the
same checks as CI and `make test-ios` to run the UI tests on a simulator.

- [Design](docs/DESIGN.md) explains how LagCapture measures latency and saves runs.
- [Testing](docs/TESTING.md) covers the Mac CLI, hardware checks and calibration.
- [Release](docs/RELEASE.md) covers TestFlight, listing text and screenshot generation.

## License

[MIT](LICENSE)
