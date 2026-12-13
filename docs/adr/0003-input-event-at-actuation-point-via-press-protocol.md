# Input Events are estimated at the Actuation Point of a protocol-shaped Press

A camera cannot see a switch actuate, and the first visible movement comes before actuation by the button's pre-travel. So we ask the user to follow a Press Protocol (hold about 1 s, pause about 1 s; accepted Hold 100 ms–2 s, Rest at least 400 ms). A still Hold gives a reliable "fully pressed" reference image. For each frame, Progress measures how far the Input Region has moved from the Rest reference image toward the Hold reference image, comparing pixel by pixel. The Input Event is the moment Progress crosses the Actuation Point, interpolated between frames. Presets are 90% for mouse and gamepad buttons (100% is never reliably reached with image noise) and 50% for mechanical key switches. Presses that do not fit the protocol, or whose Rest and Hold images differ too little to measure, become Rejected Presses rather than falling back to another method, so every statistic comes from a single, consistent definition.

## Considered Options

- **First visible movement (motion onset)**: simple and works for free-form tapping, but it measures finger-to-photon latency and overstates latency by the pre-travel. Rejected because the goal is the latency the device and system add after actuation.
- **End of Travel (bottom-out) only**: correct for microswitches, but it understates latency for switches that actuate mid-travel.
- **Mean brightness of the Input Region**: cheaper, but a key that moves without changing the region's average brightness produces no signal. Rejected in favor of comparing whole reference images.

## Consequences

- The Actuation Point is an assumption about the device that repeating the test cannot remove, and the method also assumes Progress grows roughly in step with physical travel. Every Measurement therefore also stores its Travel Range (the Latency if the button registered at the start or at the end of Travel), and results are described as estimated from actuation.
- Only a real button with independently timed actuation (for example an LED on the switch contacts) can check the Actuation Point itself. The Calibration Pattern checks everything else.
- Free-form tapping and motion-based inputs (mouse movement, analog sticks) need a different Input Kind. They are out of scope for v1.
