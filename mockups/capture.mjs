// Records the ?video tour with CDP's screencast (the compositor's own frames,
// ~30 fps at 1080p) and writes JPEGs plus their real timestamps.

import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const ROOT = path.dirname(new URL(import.meta.url).pathname);
const OUT = path.join(ROOT, "frames");
const PORT = 9444;
const HTTP = 8781;
const W = 1920, H = 1080;
const QUALITY = Number(process.env.Q || 92);
const MAX_MS = 75000;

fs.rmSync(OUT, { recursive: true, force: true });
fs.mkdirSync(OUT, { recursive: true });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const server = spawn("python3", ["-m", "http.server", String(HTTP), "--bind", "127.0.0.1"], {
  cwd: ROOT, stdio: "ignore",
});
const brave = spawn(process.env.HOME + "/.local/bin/brave", [
  "--headless=new",
  "--remote-debugging-port=" + PORT,
  "--user-data-dir=/tmp/brave-video-" + Date.now(),
  "--no-first-run",
  "--no-default-browser-check",
  "--disable-extensions",
  "--hide-scrollbars",
  "--hide-crash-restore-bubble",
  "--use-gl=angle",
  "--use-angle=gl",
  "--enable-gpu-rasterization",
  "--ignore-gpu-blocklist",
  "--force-color-profile=srgb",
  "--disable-background-timer-throttling",
  "--disable-renderer-backgrounding",
  "--disable-backgrounding-occluded-windows",
  "--window-size=" + W + "," + (H + 137),
  "about:blank",
], { stdio: "ignore" });

let ws;
const stop = () => {
  try { ws?.close(); } catch {}
  try { brave.kill("SIGTERM"); } catch {}
  try { server.kill("SIGTERM"); } catch {}
};
process.on("exit", stop);

let list = null;
for (let i = 0; i < 100; i++) {
  try {
    list = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
    if (list.length) break;
  } catch {}
  await sleep(200);
}
if (!list) { console.error("no devtools target"); process.exit(1); }

ws = new WebSocket(list.find((t) => t.type === "page").webSocketDebuggerUrl);
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });

let msgId = 0;
const pending = new Map();
let index = 0;
const stamps = [];
let tourDone = false;

ws.onmessage = (e) => {
  const m = JSON.parse(e.data);
  if (m.id && pending.has(m.id)) {
    const { res, rej } = pending.get(m.id);
    pending.delete(m.id);
    m.error ? rej(new Error(m.error.message)) : res(m.result);
    return;
  }
  if (m.method === "Page.screencastFrame") {
    const at = Date.now();
    fs.writeFileSync(path.join(OUT, `f${String(index).padStart(5, "0")}.jpg`),
      Buffer.from(m.params.data, "base64"));
    stamps.push(at);
    index++;
    ws.send(JSON.stringify({ id: ++msgId, method: "Page.screencastFrameAck",
      params: { sessionId: m.params.sessionId } }));
  }
};

const send = (method, params = {}) => new Promise((res, rej) => {
  const id = ++msgId;
  pending.set(id, { res, rej });
  ws.send(JSON.stringify({ id, method, params }));
});

await send("Page.enable");
await send("Runtime.enable");
await send("Page.navigate", { url: `http://127.0.0.1:${HTTP}/claude-themes.html?video` });
await sleep(500);
await send("Page.startScreencast", { format: "jpeg", quality: QUALITY, maxWidth: W, maxHeight: H, everyNthFrame: 1 });

const t0 = Date.now();
while (Date.now() - t0 < MAX_MS) {
  await sleep(400);
  const r = await send("Runtime.evaluate", {
    expression: "document.documentElement.dataset.tourDone || ''",
    returnByValue: true,
  });
  if (r.result?.value === "1") { tourDone = true; break; }
}
// let the last frames of the title card land before closing
await sleep(500);
await send("Page.stopScreencast").catch(() => {});

const rel = stamps.map((t) => (t - stamps[0]) / 1000);
fs.writeFileSync(path.join(OUT, "timing.json"),
  JSON.stringify({ frames: rel.length, done: tourDone, t: rel }));

console.log(`frames=${rel.length} span=${rel[rel.length - 1].toFixed(1)}s ` +
  `fps=${(rel.length / rel[rel.length - 1]).toFixed(1)} done=${tourDone}`);
stop();
process.exit(0);
