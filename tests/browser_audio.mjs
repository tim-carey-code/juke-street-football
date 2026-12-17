// Confirms the web build really plays audio (not just "no errors"): records every
// buffer handed to WebAudio and its loudness.   node tests/browser_audio.mjs
import { spawn } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const chrome = spawn("chromium", ["--headless=new", "--remote-debugging-port=9334",
  "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--autoplay-policy=no-user-gesture-required",
  "--ignore-certificate-errors", `--user-data-dir=${mkdtempSync(join(tmpdir(), "juke-"))}`, "about:blank"],
  { stdio: "ignore" });
let ws, id = 0;
const pending = new Map();
const send = (method, params = {}) => new Promise((resolve) => {
  pending.set(++id, resolve);
  ws.send(JSON.stringify({ id, method, params }));
});
const HOOK = `
window.played = [];
const start = AudioBufferSourceNode.prototype.start;
AudioBufferSourceNode.prototype.start = function (...a) {
  const b = this.buffer;
  if (b) { const d = b.getChannelData(0); let s = 0; for (let i = 0; i < d.length; i++) s += d[i] * d[i];
    window.played.push([+b.duration.toFixed(2), +Math.sqrt(s / d.length).toFixed(3), this.loop]); }
  return start.apply(this, a);
};`;
try {
  let page;
  for (let i = 0; i < 100 && !page; i++) {
    await sleep(100);
    page = await fetch("http://127.0.0.1:9334/json").then((r) => r.json())
      .then((l) => l.find((t) => t.type === "page")).catch(() => null);
  }
  ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => ws.addEventListener("open", r));
  ws.addEventListener("message", (e) => {
    const m = JSON.parse(e.data);
    pending.get(m.id)?.(m.result);
  });
  const evaluate = async (x) => (await send("Runtime.evaluate", { expression: x, returnByValue: true })).result.value;
  await send("Page.enable");
  await send("Page.addScriptToEvaluateOnNewDocument", { source: HOOK });
  // the HTTPS port, i.e. the same path a phone takes
  await send("Page.navigate", { url: "https://localhost:8061/index.html?debug=1" });
  for (let i = 0; i < 300 && !(await evaluate("!!window.jukeState")); i++) await sleep(100);
  for (const type of ["rawKeyDown", "keyUp"])
    await send("Input.dispatchKeyEvent", { type, code: "Space", key: " ", windowsVirtualKeyCode: 32 });
  await sleep(6000);
  const played = await evaluate("window.played");
  console.log("secure context:", await evaluate("isSecureContext"), "| [seconds, rms, looping]:", JSON.stringify(played));
  const music = played.some(([secs, rms]) => secs > 10 && rms > 0.02);
  console.log(music ? "music and sfx audible: ok" : "NO MUSIC SIGNAL");
  process.exitCode = music ? 0 : 1;
} finally { chrome.kill(); }
