# Input Events are estimated at the Actuation Point of a protocol-shaped Press

A camera cannot see a switch actuate, and the first visible movement comes before actuation by the button's pre-travel. So we ask the user to follow a Press Protocol (hold about 1 s, pause about 1 s; accepted Hold 100 ms–2 s, Rest at least 400 ms). A still Hold gives a reliable "fully pressed" appearance to compare against. The Input Event is the moment the Input Region has covered the Actuation Point fraction of the change from its Rest appearance to its Hold appearance, interpolated between frames. Presets are 100% for mouse and gamepad buttons and 50% for mechanical key switches. Presses that do not fit the protocol become Rejected Presses rather than falling back to another method, so every statistic comes from a single, consistent definition.

## Considered Options

- **First visible movement (motion onset)**: simple and works for free-form tapping, but it measures finger-to-photon latency and overstates latency by the pre-travel. Rejected because the goal is the latency the device and system add after actuation.
- **End of Travel (bottom-out) only**: correct for microswitches, but it understates latency for switches that actuate mid-travel.

## Consequences

- The method assumes the region's appearance changes roughly in proportion to how far the element has moved. Travel duration is shown so users can see how much the Actuation Point choice matters.
- Free-form tapping and motion-based inputs (mouse movement, analog sticks) need a different input kind. They are out of scope for v1.
