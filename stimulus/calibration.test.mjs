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
      style: {}, dataset: {},
      valueAsNumber: Number(attrs.match(/value="(\d+)"/)?.[1]),
      checkValidity() { return Number.isInteger(this.valueAsNumber); },
      addEventListener(event, callback) { this[event] = callback; },
    };
  }
  elements.position.value = "beside";
  const events = {}, pads = [];
  const addEventListener = (name, fn) => { events[name] = fn; };
  let callback, tick = 0;
  runInNewContext(script, {
    document: { getElementById: id => elements[id], addEventListener },
    window: { addEventListener },
    navigator: { getGamepads: () => pads },
    requestAnimationFrame: next => { callback = next; },
  });
  function advance(count = 1) {
    tick += count;
    callback(tick * 1000 / hz);
  }
  for (let i = 0; i <= 60; i++) advance();
  return { ...elements, advance, events, pads };
}

test("60 Hz, default calibration crosses on 62 and responds on 65", () => {
  const p = page(60);
  assert.equal(p.latency.textContent, "50.00 ms");
  for (let i = 0; i < 240; i++) {
    p.advance();
    assert.equal(parseFloat(p.bar.style.width) >= 50, i % 120 >= 62);
    assert.equal(p.response.dataset.lit === "true", i % 120 >= 65);
  }
  assert.equal(p.missed.textContent, "0");
});

test("120 Hz with custom Travel, Actuation Point, position and zero delay", () => {
  const p = page(120);
  p.travel.valueAsNumber = 8;
  p.crossing.valueAsNumber = 90;
  p.delay.valueAsNumber = 0;
  p.position.value = "higher";
  p.settings.input();
  assert.equal(p.latency.textContent, "0.00 ms");
  assert.equal(p.response.dataset.position, "higher");
  for (let i = 0; i < 128; i++) {
    p.advance();
    assert.equal(p.response.dataset.lit === "true", i === 127);
  }
});

test("a missed refresh aborts the cycle and starts a fresh Rest", () => {
  const p = page(60);
  for (let i = 0; i < 67; i++) p.advance();
  p.advance(3);
  assert.equal(p.missed.textContent, "2");
  assert.equal(p.skipped.textContent, "1");
  assert.equal(p.response.dataset.lit, "false");
  assert.equal(p.bar.style.width, "0%");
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
  const event = { code: "KeyF", button: 0, preventDefault() { prevented++; } };
  p.events.keydown(event);
  p.events.keydown(event);
  p.events.mousedown(event);
  p.events.mousedown({ ...event, button: 2 });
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
  p.events.contextmenu(event);
  p.events.wheel(event);
  assert.equal(prevented, 9);
  p.events.keydown({ key: "Escape" });
  assert.equal(p.flash.hidden, true);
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
      const fill = parseFloat(p.bar.style.width);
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
