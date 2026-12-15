# LagCapture glossary

See [Design](docs/DESIGN.md) for the measurement rules and
[Testing](ios/docs/TESTING.md) for calibration.

## Runs

- **Test Run** — One recording with its settings, measurements, corrections
  and optional title, description and expected latency.
- **Recording** — The saved video and its frame timestamps.
- **Timing Source** — Where the timestamps came from (live camera, Photos
  or a file). Photos originals can still have unverified timing.
- **Time Scale** — Multiplier that converts video time to elapsed time.
  Use 1 for normal speed and 0.125 for a known 8× slowdown.
- **Live Mode** — Record a video while analyzing incoming camera frames.
- **Replay Mode** — Analyze a saved or imported video.
- **Live Preview** — Provisional measurements during recording. The final
  results come from the saved video.
- **Setup Check** — Check for noise, flicker, low contrast and clipped
  highlights after locking the camera.
- **Analysis** — One pass of detection, pairing and statistics over a recording.

## Detection

- **Input Region** — The part of the frame containing the moving button.
- **Response Region** — The part of the display that changes after a press.
- **Detection Settings** — Regions, sensitivities, actuation point, timing
  limits, time scale and flicker reduction.
- **Sensitivity** — How small a change the detector accepts in a region.
  Higher sensitivity lowers the detection threshold.
- **Dropped Frame** — A timestamp gap longer than 1.5 nominal frame periods.
  One gap can span several missing frames.

## Presses

- **Input Kind** — The physical action the detector recognizes. Currently
  only buttons are supported.
- **Press** — One cycle of **Rest**, **Travel** down, **Hold** and **Release**.
- **Press Protocol** — The phase sequence and timing limits for a valid press.
- **Progress** — How far the button appears to have moved from rest (0)
  toward its held position (1).
- **Actuation Point** — The progress at which the switch is assumed to
  register. The camera cannot observe electrical contact.
- **Input Event** — The estimated time progress first reaches the actuation point.
- **Response Event** — The first confirmed change in the response region
  after travel begins.

## Outcomes

Each press has exactly one **Press Outcome**.

- **Measurement** — A response within the search window after the input event.
- **Rejected Press** — A press outside the protocol limits or with too little
  contrast to measure. The user can accept it with a correction.
- **Early Response** — A response during travel before the estimated input
  event. The assumed actuation point may be too late.
- **Missed Response** — No confirmed response within the search window.

## Results

- **Latency** — Time from the input event to the response event.
- **Uncertainty Interval** — Latencies consistent with the sampled frames.
  This covers frame timing only.
- **Travel Range** — Latencies obtained by assuming the switch registers
  at the start or end of travel.
- **Flagged Measurement** — A measurement with a frame gap between the
  start of travel and the response. It still counts unless excluded.
- **Correction** — A manual change to events, pairing, acceptance or exclusion.
- **Jitter** — Sample standard deviation of included latencies.

## Tooling and verification

- **Stimulus Page** — The [offline page](stimulus/index.html) that reacts
  to mouse, keyboard or gamepad input and runs the calibration pattern.
- **Calibration Pattern** — An animation that changes the screen a chosen
  number of refreshes after the simulated button reaches its actuation point.
- **Expected Latency** — The reference value used to assess a measurement.
  For the pattern, this is the programmed interval between actuation and response.
