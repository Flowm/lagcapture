# LagCapture

Measures end-to-end input-to-photon latency by filming an input device and a display with a high-speed camera, then timing how long the display takes to react to each press.

## Runs

**Test Run**:
One measurement session: a **Recording**, its **Detection Settings**, its **Corrections** and the resulting **Measurements**, with a creation time, an optional title and description, and an optional **Expected Latency**.
_Avoid_: Session, test, capture

**Recording**:
The video of a **Test Run**, keeping the timestamp of every frame.
_Avoid_: Clip, footage

**Timing Source**:
Where a **Recording**'s frame timestamps come from: the live camera, an original Photos video, or a file. It says how far the timestamps can be trusted as real capture times.
_Avoid_: Provenance, origin

**Time Scale**:
A factor that converts a file's timestamps back to real time when the video was slowed down before import. It is 1 for a video that was not slowed down.
_Avoid_: Speed factor, slow-motion factor

**Live Mode**:
Analyzing camera frames as they arrive while making a **Recording**.

**Replay Mode**:
Analyzing a video that already exists, either a saved **Recording** or an imported video.

**Live Preview**:
The provisional **Measurements** shown during **Live Mode**. When recording stops, they are replaced by the **Analysis** of the **Recording**.
_Avoid_: Live results

**Setup Check**:
A short automatic check after the camera settings are locked that measures each region's resting noise, flicker, contrast and clipped highlights, and warns about problems.
_Avoid_: Preflight, calibration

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
Everything an **Analysis** uses: the regions, each region's **Sensitivity**, the **Actuation Point**, the **Press Protocol** limits and the **Time Scale**.
_Avoid_: Config, parameters

**Sensitivity**:
How small a change from a region's resting appearance still counts as a change. The **Input Region** and the **Response Region** each have their own.
_Avoid_: Threshold (that is how sensitivity is applied, not what the user sets)

**Dropped Frame**:
A gap between two consecutive frames that is clearly longer than the frame rate allows, meaning at least one frame is missing.

## Presses

**Input Kind**:
The kind of physical action a **Test Run** measures, which decides how **Input Events** are recognized. Currently only buttons, which produce **Presses**.
_Avoid_: Input type, device type

**Press**:
One press-and-hold of a button, as seen in the **Input Region**. It has four phases: **Rest**, **Travel** (the element moving down), **Hold** (held still while fully pressed) and **Release**.
_Avoid_: Click, keypress, tap

**Press Protocol**:
The rhythm the user follows so that each **Press** has a recognizable shape: hold about 1 s, then pause about 1 s. It also sets the limits a **Press** must stay within to be accepted.
_Avoid_: Rhythm, test procedure

**Progress**:
How far the **Input Region** has moved from its **Rest** appearance toward its **Hold** appearance during a **Press**, from 0 (Rest) to 1 (Hold).
_Avoid_: Travel fraction, displacement

**Actuation Point**:
The **Progress** at which a button is assumed to register, for example 90% for mouse and gamepad buttons and 50% for mechanical keyboard switches. It is an assumption about the device, not something the video shows.
_Avoid_: Trigger point, actuation depth

**Input Event**:
The instant at which the input device registers a **Press**, estimated from the video as the moment its **Progress** reaches the **Actuation Point**.
_Avoid_: Trigger, input onset

**Response Event**:
The first moment after the start of a **Press**'s **Travel** at which the **Response Region** departs from its resting appearance.
_Avoid_: Flash, photon event

## Outcomes

**Press Outcome**:
What a **Press** resulted in. Every **Press** has exactly one: a **Measurement**, a **Rejected Press**, an **Early Response** or a **Missed Response**.
_Avoid_: Status, result

**Measurement**:
A **Press** whose **Response Event** follows its **Input Event** within the search window, giving a **Latency**, an **Uncertainty Interval** and a **Travel Range**.
_Avoid_: Sample, result, data point

**Rejected Press**:
A **Press** that does not fit the **Press Protocol** or shows too little contrast to measure, stored with the reason. A **Correction** can accept it.
_Avoid_: Invalid press, false positive

**Early Response**:
A **Press** whose **Response Event** comes during **Travel** but before the **Input Event**, which usually means the **Actuation Point** is set too late. It is not counted in the statistics.
_Avoid_: Negative latency

**Missed Response**:
A **Press** with no **Response Event** within the search window after its **Input Event**.
_Avoid_: Timeout, no response

**Latency**:
The time from an **Input Event** to its **Response Event**.
_Avoid_: Lag, delay, input lag (except in the product name)

**Uncertainty Interval**:
The range of **Latency** values consistent with the frames observed around both events. It covers frame sampling only, not wrong assumptions such as a badly chosen **Actuation Point**.
_Avoid_: Error, tolerance

**Travel Range**:
The **Latency** a **Measurement** would have if the button registered at the very start or at the very end of **Travel**. It shows how much the choice of **Actuation Point** can matter.
_Avoid_: Actuation bounds

**Flagged Measurement**:
A **Measurement** with a **Dropped Frame** anywhere between the start of **Travel** and its **Response Event**, which widens its **Uncertainty Interval**.

**Correction**:
A manual change to what an **Analysis** found: an added, deleted or moved event, a changed pairing, an accepted **Rejected Press**, or an excluded **Measurement**.
_Avoid_: Edit, override

**Jitter**:
The sample standard deviation of the **Latencies** in a **Test Run**.
_Avoid_: Variance, spread

## Tooling and verification

**Stimulus Page**:
A static offline web page, opened on the machine under test, that changes the screen as soon as any mouse, keyboard or gamepad input is pressed. It also plays the **Calibration Pattern**.
_Avoid_: Test page, flasher

**Calibration Pattern**:
A self-running mode of the **Stimulus Page** that draws a fake button following the **Press Protocol** and a response area that reacts after a set number of display refreshes, so the true **Latency** is known.
_Avoid_: Test pattern, simulation

**Expected Latency**:
The known true **Latency** of a **Test Run**, such as the delay set on the **Calibration Pattern**, used to measure how accurate the app is.
_Avoid_: Ground truth (in the UI), reference latency
