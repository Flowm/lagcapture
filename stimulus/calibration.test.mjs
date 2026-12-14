import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

// Drive the actual inline script with a deterministic refresh clock.
const html = readFileSync(new URL("index.html", import.meta.url), "utf8");
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

function page(hz) {
  const elements = {};
  for (const [, id, attrs] of html.matchAll(/id="([^"]+)"([^>]*)>/g)) {
    elements[id] = {
      style: {}, dataset: {}, hidden: attrs.includes("hidden"), disabled: attrs.includes("disabled"),
      setAttribute(key, value) { this[key] = value; },
      focus() {},
      closest() { return null; },
      set value(value) { this.raw = value; this.valueAsNumber = Number(value); },
      get value() { return this.raw; },
      valueAsNumber: Number(attrs.match(/value="(\d+)"/)?.[1]),
      checkValidity() { return Number.isInteger(this.valueAsNumber); },
      addEventListener(event, callback) { this[event] = callback; },
    };
  }
  elements.position.value = "horizontal";
  elements.band.value = "full";
  elements.flash.dataset.lit = "false";
  elements.missed.textContent = "0";
  const presets = Array.from(html.matchAll(/data-field="(\w+)" value="(\d+)"/g), ([, field, value]) => ({
    dataset: { field }, value, setAttribute(key, value) { this[key] = value; },
  }));
  const events = {}, pads = [];
  const addEventListener = (name, fn) => { events[name] = fn; };
  let callback, tick = 0;
  const context = {
    document: { getElementById: id => elements[id], querySelectorAll: () => presets, addEventListener },
    window: { addEventListener },
    performance: { now: () => tick * 1000 / hz },
    navigator: { getGamepads: () => pads },
    requestAnimationFrame: next => { callback = next; },
  };
  runInNewContext(script, context);
  function advance(count = 1) {
    tick += count;
    callback(tick * 1000 / hz);
  }
  for (let i = 0; i <= 60; i++) advance();
  const rows = () => {
    const [header, ...lines] = context.timingCSV().trim().split("\r\n");
    return lines.map(line => {
      const values = line.split(",");
      return Object.fromEntries(header.split(",").map((key, index) => [key, values[index]]));
    });
  };
  return { ...elements, advance, events, pads, presets, rows, document: context.document };
}

test("60 Hz, default calibration crosses on 62 and responds on 65", () => {
  const p = page(60);
  assert.equal(p.latency.textContent, "50.00 ms");
  for (let i = 0; i < 240; i++) {
    p.advance();
    assert.equal(parseFloat(p.bar.width) >= 50, i % 120 >= 62);
    assert.equal(p.responsePatch.dataset.lit === "true", i % 120 >= 65);
  }
  assert.equal(p.missed.textContent, "0");
});

test("120 Hz with custom Travel, Actuation Point, position and zero delay", () => {
  const p = page(120);
  p.travel.valueAsNumber = 8;
  p.crossing.valueAsNumber = 90;
  p.delay.valueAsNumber = 0;
  p.position.value = "vertical";
  p.settings.input();
  assert.equal(p.latency.textContent, "0.00 ms");
  assert.equal(p.responseTarget.transform, "translate(320 45)");
  for (let i = 0; i < 128; i++) {
    p.advance();
    assert.equal(p.responsePatch.dataset.lit === "true", i === 127);
  }
});

test("a missed refresh aborts the cycle and starts a fresh Rest", () => {
  const p = page(60);
  for (let i = 0; i < 67; i++) p.advance();
  p.advance(3);
  assert.equal(p.missed.textContent, "2");
  assert.equal(p.skipped.textContent, "1");
  assert.equal(p.responsePatch.dataset.lit, "false");
  assert.equal(p.bar.width, "0%");
  p.advance();
  assert.equal(p.cycle.textContent, "2");
  p.pause.onclick();
  p.advance(30);
  assert.equal(p.status.textContent, "Paused");
  p.pause.onclick();
  p.delay.valueAsNumber = 60;
  p.settings.input();
  assert.equal(p.latency.textContent, "— ms");
  assert.equal(p.status.dataset.warning, "true");
});

test("keyboard, mouse and gamepad stay lit until the final release", async () => {
  const p = page(60);
  p.inputMode.onclick();
  p.band.value = "middle";
  await p.startInput.onclick();
  assert.equal(p.flash.dataset.band, "middle");
  assert.equal(p.flash.dataset.lit, "false");
  let prevented = 0;
  const event = { target: p.flash, code: "KeyF", button: 0, preventDefault() { prevented++; } };
  p.events.keydown(event);
  p.events.keydown(event);
  p.events.mousedown(event);
  p.events.mousedown({ ...event, button: 2 });
  assert.equal(p.source.textContent, "Mouse");
  p.events.keyup(event);
  p.events.mouseup(event);
  assert.equal(p.flash.dataset.lit, "true");
  p.pads.push(null, { buttons: [{ pressed: true }] });
  p.advance();
  p.events.mouseup({ ...event, button: 2 });
  assert.equal(p.flash.dataset.lit, "true");
  p.pads[1].buttons[0].pressed = false;
  p.advance();
  assert.equal(p.flash.dataset.lit, "false");
  assert.equal(p.pressCount.textContent, "1");
  assert.equal(p.source.textContent, "Gamepad");
  p.flash.contextmenu(event);
  p.flash.wheel(event);
  assert.equal(prevented, 9);
  p.events.keydown({ key: "Escape" });
  assert.equal(p.flash.dataset.running, "false");
  assert.equal(p.inputSetup.hidden, false);
  p.back.onclick();
  assert.equal(p.calibration.hidden, false);
});

test("interruptions clear held inputs and show a restart warning", async () => {
  const p = page(60);
  p.inputMode.onclick();
  for (const [type, message] of [["blur", /Focus lost/], ["gamepaddisconnected", /disconnected/]]) {
    await p.startInput.onclick();
    p.events.keydown({ code: "Space", preventDefault() {} });
    assert.equal(p.flash.dataset.lit, "true");
    p.events[type]();
    assert.equal(p.flash.dataset.lit, "false");
    assert.equal(p.inputSetup.hidden, false);
    assert.match(p.warning.textContent, message);
  }
});

test("preset crossings fall halfway between adjacent levels", () => {
  for (const percent of [50, 90]) {
    const p = page(60);
    p.crossing.valueAsNumber = percent;
    p.settings.input();
    let previous = 0;
    for (let i = 0; i < 66; i++) {
      p.advance();
      const fill = parseFloat(p.bar.width);
      if (previous < percent && fill >= percent) {
        assert.ok(Math.abs((previous + fill) / 2 - percent) < 1e-8);
      }
      previous = fill;
    }
    assert.equal(previous, 100);
  }
});

test("Travel leaves at least 100 ms fully pressed even with zero delay", () => {
  for (const [hz, limit] of [[60, 55], [120, 109], [75, 68]]) {
    const p = page(hz);
    p.delay.valueAsNumber = 0;
    p.travel.valueAsNumber = hz;
    p.settings.input();
    assert.match(p.status.textContent, /100 ms Hold/);
    assert.equal(p.latency.textContent, "— ms");
    p.travel.valueAsNumber = limit;
    p.settings.input();
    assert.equal(p.latency.textContent, "0.00 ms");
    p.travel.valueAsNumber++;
    p.settings.input();
    assert.equal(p.status.dataset.warning, "true");
  }
});

test("filmed step pattern marks the crossing and response on the requested refresh", () => {
  for (const delay of [0, 5, 10]) {
    const p = page(143.85);
    const select = (field, n) => p.presets.find(b => b.dataset.field === field && Number(b.value) === n).onclick();
    select("travel", 1);
    select("delay", delay);
    p.showFrames.checked = true;
    p.showFrames.onchange();
    p.swap.checked = true;
    p.swap.onchange();
    assert.equal(p.inputTarget.transform, "translate(588 120)");
    assert.equal(p.responseTarget.transform, "translate(52 120)");
    for (let i = 0; i < 288; i++) {
      p.advance();
      assert.equal(p.frameNumber.textContent, String(i - 144));
      assert.equal(p.bar.width, "100%");
      assert.equal(p.bar.dataset.lit === "true", i >= 144);
      assert.equal(p.responsePatch.dataset.lit === "true", i >= 144 + delay);
    }
    p.advance();
    assert.equal(p.bar.dataset.lit, "false");
    assert.equal(p.responsePatch.dataset.lit, "false");
    assert.equal(p.observed.textContent, (1000 * delay / 143.85).toFixed(2) + " ms");
    const [row, next] = p.rows();
    assert.equal(row.outcome, "complete");
    assert.equal(row.input_side, "right");
    assert.equal(row.delay_frames, String(delay));
    assert.ok(Math.abs(Number(row.callback_delay_ms) - Number(row.expected_ms)) < 1e-6);
    assert.equal(next.outcome, "running");
    assert.equal(next.callback_delay_ms, "");
  }
});

test("CSV preserves callback jitter, pauses, interrupted cycles and skipped responses", () => {
  const p = page(60);
  for (let i = 0; i < 65; i++) p.advance();
  p.advance(1.2);
  assert.equal(p.latency.textContent, "50.00 ms");
  assert.equal(p.observed.textContent, "53.33 ms");
  p.pause.onclick();
  p.pause.onclick();
  for (let i = 0; i < 63; i++) p.advance();
  p.advance(4);
  assert.equal(p.skipped.textContent, "2");
  p.advance();
  p.delay.valueAsNumber = 5;
  p.settings.input();
  p.advance();
  const [paused, skipped, changed, fresh] = p.rows();
  assert.equal(paused.outcome, "paused");
  assert.equal(Number(paused.callback_delay_ms).toFixed(2), "53.33");
  assert.equal(skipped.outcome, "skipped");
  assert.equal(skipped.missed_refreshes, "3");
  assert.equal(skipped.response_ms, "");
  assert.equal(skipped.callback_delay_ms, "");
  assert.equal(changed.outcome, "interrupted");
  assert.equal(changed.delay_frames, "3");
  assert.equal(fresh.delay_frames, "5");
  assert.equal(p.missed.textContent, "3");
});

test("sustained refresh change triggers a new measurement", () => {
  const p = page(60);
  p.advance();
  for (let i = 0; i < 6; i++) p.advance(0.5);
  assert.equal(p.latency.textContent, "— ms");
  assert.equal(p.rows()[0].outcome, "interrupted");
  for (let i = 0; i <= 60; i++) p.advance(0.5);
  assert.equal(p.rate.textContent, "120.00 Hz");
  assert.equal(p.latency.textContent, "25.00 ms");
});

test("settings warn about delays outside the response window", () => {
  const p = page(60);
  p.delay.valueAsNumber = 31;
  p.settings.input();
  assert.match(p.advice.textContent, /500 ms/);
  p.delay.valueAsNumber = 30;
  p.settings.input();
  assert.equal(p.advice.hidden, true);
});

test("a faster display can make an invalid pattern fit without a manual recheck", () => {
  const p = page(60);
  p.delay.valueAsNumber = 60;
  p.settings.input();
  assert.match(p.status.textContent, /must fit/);
  for (let i = 0; i < 68; i++) p.advance(0.5);
  assert.equal(p.rate.textContent, "120.00 Hz");
  assert.equal(p.latency.textContent, "500.00 ms");
  p.advance(0.5);
  assert.equal(p.rows().length, 1);
});

test("horizontal and vertical pairs update filming advice, target placement and CSV", () => {
  const p = page(60);
  assert.match(p.orientation.textContent, /landscape/);
  p.advance();
  p.position.value = "vertical";
  p.settings.input();
  assert.match(p.orientation.textContent, /portrait/);
  assert.match(p.alignment.textContent, /display/);
  assert.equal(p.inputTarget.transform, "translate(320 202)");
  assert.equal(p.responseTarget.transform, "translate(320 45)");
  p.advance();
  p.swap.checked = true;
  p.swap.onchange();
  assert.equal(p.responseTarget.transform, "translate(320 202)");
  assert.equal(p.inputTarget.transform, "translate(320 45)");
  p.advance();
  assert.deepEqual(p.rows().map(r => [r.position, r.input_side]), [
    ["horizontal", "left"], ["vertical", "bottom"], ["vertical", "top"],
  ]);
});

test("the test keeps the controls visible and stops when leaving input mode", async () => {
  const p = page(60);
  p.inputMode.onclick();
  p.band.value = "bottom";
  p.band.onchange();
  await p.startInput.onclick();
  assert.equal(p.header.hidden, false);
  assert.equal(p.inputSetup.hidden, false);
  assert.equal(p.flash.dataset.band, "bottom");
  assert.equal(p.useFullscreen, undefined);
  assert.equal(p.startInput.textContent, "Stop test");
  p.events.mousedown({ target: p.startInput, button: 0 });
  assert.equal(p.flash.dataset.lit, "false");
  p.events.mousedown({ target: p.flash, button: 0, preventDefault() {} });
  assert.equal(p.flash.dataset.lit, "true");
  p.back.onclick();
  assert.equal(p.flash.dataset.lit, "false");
  assert.equal(p.inputSetup.hidden, true);
  assert.equal(p.startInput.textContent, "Start test");
});

test("the header controls fullscreen independently of the test", async () => {
  const p = page(60);
  const root = { requestFullscreen() { p.document.fullscreenElement = root; } };
  p.document.documentElement = root;
  p.document.exitFullscreen = () => { p.document.fullscreenElement = null; };
  p.inputMode.onclick();
  await p.startInput.onclick();
  assert.equal(p.document.fullscreenElement, undefined);
  await p.fullscreen.onclick();
  p.events.fullscreenchange();
  assert.equal(p.fullscreenLabel.textContent, "Exit full screen");
  assert.equal(p.flash.dataset.running, "true");
  p.events.keydown({ key: "Enter", target: { closest: () => p.fullscreen } });
  assert.equal(p.flash.dataset.lit, "false");
  const key = { key: "k", target: { closest: () => p.fullscreen }, preventDefault() {} };
  p.events.keydown(key);
  assert.equal(p.flash.dataset.lit, "true");
  p.events.keyup(key);
  assert.equal(p.pressCount.textContent, "1");
  await p.startInput.onclick();
  assert.equal(p.document.fullscreenElement, root);
  await p.fullscreen.onclick();
  p.events.fullscreenchange();
  assert.equal(p.fullscreenLabel.textContent, "Full screen");
});

test("a late pointer lock cannot trap the cursor after Stop", async () => {
  const p = page(60);
  p.flash.requestPointerLock = () => {};
  p.document.exitPointerLock = () => { p.document.pointerLockElement = null; };
  p.inputMode.onclick();
  p.useLock.checked = true;
  await p.startInput.onclick();
  await p.startInput.onclick();
  p.document.pointerLockElement = p.flash;
  p.events.pointerlockchange();
  assert.equal(p.document.pointerLockElement, null);
});

test("stats count only completed holds, exclude repeats and retain totals across stops", async () => {
  const p = page(100);
  p.inputMode.onclick();
  await p.startInput.onclick();
  const key = { code: "KeyA", preventDefault() {} };
  p.events.keydown(key);
  p.advance(10);
  p.events.keydown({ ...key, repeat: true });
  p.advance(20);
  p.events.keyup(key);
  assert.equal(p.lastHold.textContent, "300 ms");
  assert.equal(p.lastRest.textContent, "— ms");
  p.advance(45);
  p.events.mousedown({ target: p.flash, button: 2, preventDefault() {} });
  p.advance(50);
  p.events.mouseup({ target: p.back, button: 2, preventDefault() {} });
  assert.equal(p.source.textContent, "Mouse");
  assert.equal(p.pressCount.textContent, "2");
  assert.equal(p.lastHold.textContent, "500 ms");
  assert.equal(p.meanHold.textContent, "400 ms");
  assert.equal(p.lastRest.textContent, "450 ms");
  p.events.keydown(key);
  p.events.blur();
  assert.equal(p.pressCount.textContent, "2");
  await p.startInput.onclick();
  p.pads.push({ buttons: [{ pressed: true }] });
  p.advance();
  p.pads[0].buttons[0].pressed = false;
  p.advance(5);
  assert.equal(p.pressCount.textContent, "3");
  assert.equal(p.lastHold.textContent, "50 ms");
  assert.equal(p.source.textContent, "Gamepad");
  assert.equal(p.lastRest.textContent, "— ms");
  p.resetStats.onclick();
  assert.equal(p.meanHold.textContent, "— ms");
  assert.equal(p.pressCount.textContent, "0");
  assert.equal(p.flash.dataset.running, "true");
  await p.startInput.onclick();
  assert.equal(p.flash.dataset.running, "false");
});

test("nearby display rates are distinguished from ordinary callback jitter", () => {
  const p = page(120);
  p.advance();
  for (let i = 0; i < 24; i++) p.advance(i % 2 ? 0.9 : 1.1);
  assert.equal(p.rate.textContent, "120.00 Hz");
  for (let i = 0; i < 24; i++) p.advance(120 / 144);
  assert.equal(p.rate.textContent, "— Hz");
  for (let i = 0; i <= 60; i++) p.advance(120 / 144);
  assert.equal(p.rate.textContent, "144.00 Hz");
});

test("back-to-back skipped callbacks are all accounted for in the export", () => {
  const p = page(60);
  p.advance();
  p.advance(3);
  p.advance(4);
  const rows = p.rows();
  assert.equal(rows.length, 3);
  assert.equal(rows[2].outcome, "running");
  assert.equal(rows.reduce((sum, row) => sum + Number(row.missed_refreshes), 0), Number(p.missed.textContent));
});
