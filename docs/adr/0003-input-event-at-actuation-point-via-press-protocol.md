# Input Events are estimated at the Actuation Point of a protocol-shaped Press

A camera sees button travel but cannot tell when the switch registers. The [live guide](../../ios/LagCaptureKit/Sources/LagCaptureCore/GuideRhythm.swift) cues 750 ms of Rest and 500 ms of Hold by default. The detector accepts at least 400 ms of Rest and 100 ms to 2 s of Hold with default settings.

These pauses provide two reference images. For each frame, compare pixels with both references to estimate Progress. Interpolate the Input Event where Progress crosses the Actuation Point. If Progress jumps from 0 to 1 in a single frame, use the midpoint between the two timestamps because no intermediate position was observed.

Use 50% for mechanical keys and 90% for mouse and gamepad buttons because image noise makes 100% unreliable. Reject presses outside the protocol or with too little contrast so all measurements use the same definition.

## Considered Options

- **First visible movement (motion onset)**: simple and works for free-form tapping, but it measures finger-to-photon latency and overstates latency by the pre-travel. Rejected because the goal is the latency the device and system add after actuation.
- **End of Travel (bottom-out) only**: correct for microswitches, but it understates latency for switches that actuate mid-travel.
- **Mean brightness of the Input Region**: cheaper, but a key that moves without changing the region's average brightness produces no signal. Rejected in favor of comparing whole reference images.

## Consequences

- The Actuation Point is an assumption about the device that repeating the test cannot remove, and the method also assumes Progress grows roughly in step with physical travel. Every Measurement therefore also stores its Travel Range (the Latency if the button registered at the start or at the end of Travel), and results are described as estimated from actuation.
- Only a real button with independently timed actuation (for example an LED on the switch contacts) can check the Actuation Point itself. The Calibration Pattern checks everything else.
- Free-form tapping and motion-based inputs (mouse movement, analog sticks) need a different Input Kind. They are out of scope for v1.
