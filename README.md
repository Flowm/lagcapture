# LagCapture

Measure input latency with an iPhone. Film a button and the screen in one
shot or import a high-speed video. LagCapture estimates the time from each
press to the screen’s response in milliseconds. Check it frame by frame.

Choose **Import Video → Demo** to analyze 12 simulated key presses without
camera or Photos access. For a walkthrough, choose **Start tutorial** in
an empty library. Tap the life preserver in the upper left
of **Runs** to open **Support**. From there you can revisit the tutorial,
troubleshoot a problem, or open **Diagnostics** or **Privacy**.
For a real measurement, open the [offline Stimulus Page](stimulus/index.html)
on the display and choose **Input test → Start test**.

Video shows button travel. The point where the switch registers is an
estimate. At 240 fps, frames are about 4.17 ms apart. Check the sampling
intervals and flagged gaps before drawing conclusions from small differences.

Runs stay on your iPhone. Imported videos can include audio and location
metadata that travel with the original if you share it.

## Development

Open `ios/LagCapture.xcodeproj` in Xcode 27.2 and select **LagCapture**.
The app targets iOS 27. From the repository root, run `make -C ios help`
for commands, `make -C ios check` for the CI checks or `make -C ios test`
for package and simulator UI tests.

- [Design](docs/DESIGN.md) explains how LagCapture measures latency and saves runs.
- [Testing](ios/docs/TESTING.md) covers the Mac CLI, hardware checks and calibration.
- [Release](ios/docs/RELEASE.md) covers TestFlight, listing text and screenshot generation.

## License

[MIT](LICENSE)
