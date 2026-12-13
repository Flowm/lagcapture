# LagCapture

Measures end-to-end input-to-photon latency by filming an input device and a display with a high-speed camera, then timing how long the display takes to react to each press.

## Runs

**Test Run**:
One measurement session: a **Recording**, its **Detection Settings**, its **Corrections** and the resulting **Measurements**, with a creation time and an optional title and description.
_Avoid_: Session, test, capture

**Recording**:
The video of a **Test Run**, keeping the original capture time of every frame.
_Avoid_: Clip, footage

**Live Mode**:
Analyzing camera frames as they arrive while making a **Recording**.

**Replay Mode**:
Analyzing a video that already exists, either a saved **Recording** or an imported video.

**Live Preview**:
The provisional **Measurements** shown during **Live Mode**. When recording stops, they are replaced by the **Analysis** of the **Recording**.
_Avoid_: Live results

**Analysis**:
One pass of detection, pairing and statistics over a **Recording** with given **Detection Settings**. Running a new **Analysis** replaces the previous one and discards its **Corrections**.
_Avoid_: Processing, evaluation

## Detection

**Input Region**:
The area of the frame that covers the input element being pressed, such as a key, mouse button or gamepad button.
_Avoid_: ROI, zone, input area

**Response Region**:
The area of the frame that covers the part of the display that reacts to the input.
_Avoid_: ROI, zone, screen area

**Detection Settings**:
The **Input Region**, **Response Region**, **Sensitivity** and other parameters that an **Analysis** uses.
_Avoid_: Config, parameters

**Sensitivity**:
How small a change from a region's resting appearance still counts as a change.
_Avoid_: Threshold (that is how sensitivity is applied, not what the user sets)

**Dropped Frame**:
A frame that the frame rate says should exist but is missing from the **Recording**.

## Events and results

**Input Kind**:
The kind of physical action a **Test Run** measures, which decides how **Input Events** are recognized. Currently only buttons, which produce **Presses**.
_Avoid_: Input type, device type

**Press**:
One press-and-hold of a button, as seen in the **Input Region**. It has four phases: **Rest**, **Travel** (the element moving down), **Hold** (held still while fully pressed) and **Release**.
_Avoid_: Click, keypress, tap

**Press Protocol**:
The rhythm the user follows so that each **Press** has a recognizable shape: hold about 1 s, then pause about 1 s. It also sets the limits a **Press** must stay within to be accepted.
_Avoid_: Pattern, rhythm, test procedure

**Rejected Press**:
A **Press** that does not fit the **Press Protocol**, stored with the reason. It produces no **Measurement** unless a **Correction** accepts it.
_Avoid_: Invalid press, false positive

**Actuation Point**:
How far along its **Travel** a button registers, given as a fraction of the change from the **Rest** appearance to the **Hold** appearance. For example, 100% for mouse buttons and 50% for mechanical keyboard switches.
_Avoid_: Trigger point, actuation depth

**Input Event**:
The instant at which the input device registers a **Press**, as estimated from the video: the moment the **Press** reaches its **Actuation Point**.
_Avoid_: Trigger, input onset

**Response Event**:
The first moment after an **Input Event** at which the **Response Region** departs from its resting appearance.
_Avoid_: Flash, photon event

**Measurement**:
One **Input Event** paired with its **Response Event**, giving a **Latency** and an **Uncertainty Interval**.
_Avoid_: Sample, result, data point

**Latency**:
The time from an **Input Event** to its **Response Event**.
_Avoid_: Lag, delay, input lag (except in the product name)

**Uncertainty Interval**:
The range of **Latency** values that are consistent with the frames actually observed around both events.
_Avoid_: Error, tolerance

**Early Response**:
A change in the **Response Region** that starts during **Travel** but before the **Input Event**, which usually means the **Actuation Point** is set too late. It is not counted in the statistics.
_Avoid_: Negative latency

**Flagged Measurement**:
A **Measurement** where a **Dropped Frame** falls next to either of its events, which widens its **Uncertainty Interval**.

**Correction**:
A manual change to what an **Analysis** detected: an added, deleted or moved event, or a changed pairing.
_Avoid_: Edit, override

**Jitter**:
The standard deviation of the **Latencies** in a **Test Run**.
_Avoid_: Variance, spread

## Tooling

**Stimulus Page**:
A static offline web page, opened on the machine under test, that changes the screen as soon as any mouse, keyboard or gamepad input is pressed.
_Avoid_: Test page, flasher
