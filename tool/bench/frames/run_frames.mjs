// Drives the frame benchmark (web_frames.dart) or the first-frame measurement
// of a real web build in Chrome with an emulated Android phone, through the
// DevTools protocol (Node 22, no packages):
//
//   node tool/bench/frames/run_frames.mjs frames <url> <cpuRate> <out.json>
//   node tool/bench/frames/run_frames.mjs load <url> <cpuRate> <out.json> [network]
//
// `network` is `none` (default) or `4g` (slow 4G: 150 ms, 1.6 Mbit/s down).
// Chrome runs with a window (real GPU), a fresh profile and no cache.
import { spawn } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const [mode, url, rateArg, out, network = 'none'] = process.argv.slice(2);
const cpuRate = Number(rateArg);
const chrome =
  process.env.CHROME ??
  'C:/Program Files/Google/Chrome/Application/chrome.exe';
const port = 9300 + Math.floor(Math.random() * 500);
const profile = mkdtempSync(join(tmpdir(), 'quizmo-frames-'));
const browser = spawn(chrome, [
  `--remote-debugging-port=${port}`,
  `--user-data-dir=${profile}`,
  '--no-first-run',
  '--no-default-browser-check',
  '--disable-extensions',
  '--disable-background-timer-throttling',
  '--disable-renderer-backgrounding',
  '--disable-backgrounding-occluded-windows',
  '--window-size=520,1000',
  'about:blank',
]);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function json(path) {
  for (let i = 0; i < 100; i++) {
    try {
      return await (await fetch(`http://127.0.0.1:${port}${path}`)).json();
    } catch {
      await sleep(100);
    }
  }
  throw new Error('Chrome did not start');
}

const pages = await json('/json/list');
const page = pages.find((p) => p.type === 'page');
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r, { once: true }));
let nextId = 1;
const waiting = new Map();
ws.addEventListener('message', (event) => {
  const message = JSON.parse(event.data);
  if (message.id && waiting.has(message.id)) {
    const { resolve, reject } = waiting.get(message.id);
    waiting.delete(message.id);
    message.error ? reject(new Error(message.error.message)) : resolve(message.result);
  }
});
const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const id = nextId++;
    waiting.set(id, { resolve, reject });
    ws.send(JSON.stringify({ id, method, params }));
  });
const evaluate = async (expression) =>
  (await send('Runtime.evaluate', { expression, returnByValue: true })).result.value;

// An Android phone of the size of a Pixel 7.
await send('Page.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Emulation.setDeviceMetricsOverride', {
  width: 412,
  height: 915,
  deviceScaleFactor: 2.625,
  mobile: true,
});
await send('Emulation.setUserAgentOverride', {
  userAgent:
    'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 ' +
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
  platform: 'Android',
});
await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
await send('Emulation.setCPUThrottlingRate', { rate: cpuRate });
if (network === '4g') {
  await send('Network.emulateNetworkConditions', {
    offline: false,
    latency: 150,
    downloadThroughput: (1.6 * 1024 * 1024) / 8,
    uploadThroughput: (750 * 1024) / 8,
  });
}
// Every animation frame of the browser, to see dropped frames as the user does.
await send('Page.addScriptToEvaluateOnNewDocument', {
  source:
    'window.__raf=[];(function f(t){window.__raf.push(t);requestAnimationFrame(f)})' +
    '(performance.now());',
});

const started = Date.now();
await send('Page.navigate', { url });
let result;
try {
  if (mode === 'frames') {
    while (!(await evaluate('window.__benchDone === true'))) {
      if (Date.now() - started > 15 * 60 * 1000) throw new Error('timeout');
      await sleep(1000);
    }
    const bench = JSON.parse(await evaluate('window.__bench'));
    const raf = await evaluate('window.__raf');
    bench.raf = {};
    for (const [scene, { start, end }] of Object.entries(bench.marks)) {
      const inScene = raf.filter((t) => t >= start && t <= end);
      bench.raf[scene] = inScene.slice(1).map((t, i) => t - inScene[i]);
    }
    result = { mode, url, cpuRate, ...bench };
  } else {
    let firstFrame;
    while ((firstFrame = await evaluate('window.__firstFrame')) == null) {
      if (Date.now() - started > 5 * 60 * 1000) throw new Error('timeout');
      await sleep(100);
    }
    const bytes = await evaluate(
      'performance.getEntriesByType("resource").reduce((s,e)=>s+(e.encodedBodySize||e.transferSize||0),0)',
    );
    const renderer = (await evaluate(
      'performance.getEntriesByType("resource").some((e)=>e.name.endsWith(".wasm")&&e.name.includes("main.dart"))',
    ))
      ? 'wasm'
      : 'js';
    result = { mode, url, cpuRate, network, renderer, firstFrameMs: firstFrame, bytes };
  }
} finally {
  ws.close();
  browser.kill();
  await sleep(500);
  try {
    rmSync(profile, { recursive: true, force: true });
  } catch {}
}
writeFileSync(out, JSON.stringify(result));
console.log(JSON.stringify({ ...result, frames: undefined, raf: undefined }));
process.exit(0);
