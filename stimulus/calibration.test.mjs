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
  let callback, tick = 0;
  runInNewContext(script, {
    document: { getElementById: id => elements[id], addEventListener() {} },
    requestAnimationFrame: next => { callback = next; },
  });
  function advance(count = 1) {
    tick += count;
    callback(tick * 1000 / hz);
  }
  for (let i = 0; i <= 60; i++) advance();
  return { ...elements, advance };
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
