// Plays the exported web build in headless Chromium with real touch / key events.
//   python tools/serve.py &   then   node tests/browser_play.mjs [outdir]
// Needs Node 22+ and chromium. ?debug=1 makes the game publish window.jukeState.
import { spawn } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const OUT = process.argv[2] ?? "build/playtest";
mkdirSync(OUT, { recursive: true });
const URL_ = "http://localhost:8060/index.html?debug=1";
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const chrome = spawn("chromium", ["--headless=new", "--remote-debugging-port=9333",
  "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--autoplay-policy=no-user-gesture-required",
  `--user-data-dir=${mkdtempSync(join(tmpdir(), "juke-"))}`, "about:blank"], { stdio: "ignore" });

let ws, nextId = 0;
const pending = new Map(), errors = [];
const send = (method, params = {}) => new Promise((resolve, reject) => {
  const id = ++nextId;
  pending.set(id, { resolve, reject });
  ws.send(JSON.stringify({ id, method, params }));
});
const evaluate = async (expression) =>
  (await send("Runtime.evaluate", { expression, returnByValue: true })).result.value;
const state = () => evaluate("window.jukeState || null");
const shot = async (name) => writeFileSync(join(OUT, `${name}.png`),
  Buffer.from((await send("Page.captureScreenshot")).data, "base64"));

async function connect() {
  for (let i = 0; i < 100; i++) {
    try {
      const list = await (await fetch("http://127.0.0.1:9333/json")).json();
      const page = list.find((t) => t.type === "page");
      if (page) { ws = new WebSocket(page.webSocketDebuggerUrl); break; }
    } catch {}
    await sleep(100);
  }
  await new Promise((r) => ws.addEventListener("open", r));
  ws.addEventListener("message", (e) => {
    const m = JSON.parse(e.data);
    if (m.id) {
      const p = pending.get(m.id); pending.delete(m.id);
      m.error ? p.reject(new Error(m.error.message)) : p.resolve(m.result);
    } else if (m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails.text);
    else if (m.method === "Runtime.consoleAPICalled" && ["error", "warning"].includes(m.params.type))
      errors.push(m.params.args.map((a) => a.value ?? a.description).join(" "));
  });
}

async function load(width, height, dpr, mobile) {
  await send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: dpr, mobile });
  await send("Emulation.setTouchEmulationEnabled", { enabled: mobile });
  await send("Page.navigate", { url: URL_ });
  const t0 = Date.now();
  while (Date.now() - t0 < 30000) { if (await state()) break; await sleep(100); }
  await sleep(500);
  return Date.now() - t0 - 500;
}

const touch = (type, x, y) => send("Input.dispatchTouchEvent",
  { type, touchPoints: type === "touchEnd" ? [] : [{ x, y, id: 1 }] });
const tapAt = async (x, y) => { await touch("touchStart", x, y); await sleep(60); await touch("touchEnd"); };
const KEYS = { Space: [32, " "], ArrowLeft: [37, "ArrowLeft"], ArrowRight: [39, "ArrowRight"], ArrowUp: [38, "ArrowUp"] };
const key = (type, code) => send("Input.dispatchKeyEvent",
  { type, code, key: KEYS[code][1], windowsVirtualKeyCode: KEYS[code][0] });

function steer(s) {          // same idea as tests/bot.gd
  let best = s.x, cost = Infinity;
  for (let lane = 0; lane < 9; lane++) {
    const x = 10 + (lane * 128) / 8;
    let c = Math.abs(x - s.x) * 0.004 + Math.abs(x - 74) * 0.002;
    for (const [kind, st, dx, dy] of s.defenders) {
      if (st === "down" || dy > 4 || dy < -150) continue;
      const off = Math.abs(s.x + dx - x);
      if (off < 34) c += (1 - off / 34) * (1 + dy / 170) * (kind === "big" ? 2 : 1);
    }
    if (c < cost) { cost = c; best = x; }
  }
  return Math.max(-1, Math.min(1, (best - s.x) / 14));
}

const threat = (s) => s.defenders.find(([, st, dx, dy]) =>
  st !== "down" && st !== "stagger" && dy < 6 && Math.hypot(dx, dy) < (st === "run" ? 36 : 40));

async function playTouch(label, maxMs) {
  const size = await evaluate("[innerWidth, innerHeight]");
  const ox = size[0] / 2, oy = size[1] * 0.85;
  let down = false, shots = 0, lastTap = 0, fps = [], s;
  const t0 = Date.now(), seen = new Set();
  while (Date.now() - t0 < maxMs) {
    s = await state();
    if (s.phase === "over") break;
    fps.push(s.fps);
    for (const k of [s.action, s.phase]) if (k && !seen.has(k)) { seen.add(k); await shot(`${label}-${k}`); }
    const th = threat(s);
    if (th && Date.now() - lastTap > 400) {
      if (down) { await touch("touchEnd"); down = false; }
      // drag opposite the threat first so the tap cuts that way
      await tapAt(ox, oy);
      lastTap = Date.now();
    } else {
      const want = steer(s);
      if (!down) { await touch("touchStart", ox, oy); down = true; }
      await touch("touchMove", ox + want * 45, oy);
    }
    if (Date.now() - t0 > (shots + 1) * 4000) await shot(`${label}-t${++shots * 4}`);
    await sleep(30);
  }
  if (down) await touch("touchEnd");
  await sleep(1200);
  await shot(`${label}-over`);
  return { secs: (Date.now() - t0) / 1000, final: await state(), seen: [...seen],
    fps: fps.sort((a, b) => a - b)[Math.floor(fps.length / 2)] };
}

// Hold (thumb or Space) while a defender closes, let go when they are in reach.
async function stiffCheck(label, mobile) {
  for (let attempt = 0; attempt < 8; attempt++) {
    const s = await state();
    if (s.phase === "over") { await sleep(800); mobile ? await tapAt(195, 600) : await tapSpace(); await sleep(200); }
    const before = (await state()).stats.break;
    mobile ? await touch("touchStart", 195, 700) : await key("rawKeyDown", "Space");
    let now;
    for (let i = 0; i < 150; i++) {
      now = await state();
      if (now.phase !== "play") break;
      if (now.defenders.some(([k, st, dx, dy]) => st === "run" && k !== "big" && dy < 0 && Math.hypot(dx, dy) < 26)) break;
      await sleep(20);
    }
    mobile ? await touch("touchEnd") : await key("keyUp", "Space");
    await sleep(150);
    const after = await state();
    await shot(`${label}-stiff`);
    if (after.stats.break > before) return `worked on attempt ${attempt + 1}`;
    await sleep(500);
  }
  return "NEVER BROKE A TACKLE";
}
const tapSpace = async () => { await key("rawKeyDown", "Space"); await sleep(50); await key("keyUp", "Space"); };

async function playKeys(label, maxMs) {
  let held = null, lastTap = 0, s;
  const t0 = Date.now();
  while (Date.now() - t0 < maxMs) {
    s = await state();
    if (s.phase === "over") break;
    const want = steer(s);
    const code = want > 0.3 ? "ArrowRight" : want < -0.3 ? "ArrowLeft" : null;
    if (code !== held) {
      if (held) await key("keyUp", held);
      if (code) await key("rawKeyDown", code);
      held = code;
    }
    if (threat(s) && Date.now() - lastTap > 400) {
      await key("rawKeyDown", "Space"); await sleep(50); await key("keyUp", "Space");
      lastTap = Date.now();
    }
    await sleep(30);
  }
  if (held) await key("keyUp", held);
  await sleep(1200);
  await shot(`${label}-over`);
  return { secs: (Date.now() - t0) / 1000, final: await state() };
}

try {
  await connect();
  await send("Runtime.enable");
  await send("Page.enable");
  const brief = (r) => ({ secs: r.secs.toFixed(1), score: r.final.score, level: r.final.level,
    phase: r.final.phase, fps: r.fps, ...r.final.stats, seen: r.seen });

  console.log("phone load ms:", await load(390, 844, 3, true));
  console.log("view:", (await state()).view);
  await shot("phone-title");
  await tapAt(195, 600);
  await sleep(150);
  for (let run = 1; run <= 3; run++) {
    console.log(`touch run ${run}:`, brief(await playTouch(`phone${run}`, 75000)));
    await tapAt(195, 600);                       // one tap restarts
    await sleep(200);
    console.log("  restarted with one tap:", (await state()).phase === "play");
  }

  console.log("touch hold-release stiff arm:", await stiffCheck("phone", true));
  console.log("desktop load ms:", await load(1280, 720, 1, false));
  console.log("view:", (await state()).view);
  await shot("desktop-title");
  await key("rawKeyDown", "Space"); await key("keyUp", "Space");
  await sleep(1500);
  await shot("desktop-play");
  console.log("keyboard run:", brief(await playKeys("desktop", 75000)));

  await load(1280, 720, 1, false);
  await tapSpace();
  console.log("keyboard hold-release stiff arm:", await stiffCheck("desktop", false));
  await load(800, 450, 1, false);
  await key("rawKeyDown", "Space"); await key("keyUp", "Space");
  await sleep(2000);
  await shot("iframe-800x450");
} finally {
  console.log("console errors/warnings:", errors.length ? [...new Set(errors)] : "none");
  chrome.kill();
}
