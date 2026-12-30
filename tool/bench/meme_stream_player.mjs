// A Quizmo web player in Chromium or WebKit (Playwright) for the meme
// streaming test (#211): joins the host, keeps the page open and writes the
// device's picture numbers (globalThis.quizmoMemeStats) and memory every few
// seconds to a JSON file.
//
// Needs Playwright outside the repository (`npm i playwright`,
// `npx playwright install webkit chromium`); host: tool/bench/meme_stream_host.dart.
// node meme_stream_player.mjs <chromium|webkit> <url> <name> <out.json> [profile] [seconds]
// RELOAD_AT=<seconds> reloads the page once (disk cache check).
import { chromium, webkit, devices } from 'playwright';
import fs from 'node:fs';

const [kind, url, name, out, profile = '', seconds = '900'] = process.argv.slice(2);
const engine = kind === 'webkit' ? webkit : chromium;
const device = profile ? devices[profile] : undefined;
const browser = await engine.launch({ headless: true });
const context = await browser.newContext({ ...(device ?? {}), locale: 'de-DE' });
const page = await context.newPage();
const log = { kind, profile, name, url, started: Date.now(), samples: [], errors: [], steps: [] };
const step = (text) => { log.steps.push({ at: Date.now() - log.started, text }); console.log(`[${name}] ${text}`); };
page.on('console', (m) => { if (m.type() === 'error') log.errors.push(m.text().slice(0, 300)); });
page.on('pageerror', (e) => log.errors.push(String(e).slice(0, 300)));

const save = () => fs.writeFileSync(out, JSON.stringify(log, null, 1));
async function sample() {
  try {
    const s = await page.evaluate(() => ({
      stats: globalThis.quizmoMemeStats ?? null,
      heap: performance.memory ? performance.memory.usedJSHeapSize : null,
      wasm: performance.getEntriesByType('resource').some((e) => e.name.endsWith('main.dart.wasm')),
    }));
    log.samples.push({ at: Date.now() - log.started, ...s });
    save();
  } catch (e) { log.errors.push('sample: ' + e); }
}

async function enableSemantics() {
  // Flutter draws on a canvas; its accessibility tree gives roles and names.
  for (let i = 0; i < 60; i++) {
    const placeholder = page.locator('flt-semantics-placeholder');
    if (await placeholder.count()) {
      await placeholder.dispatchEvent('click');
      return;
    }
    await page.waitForTimeout(500);
  }
  throw new Error('Flutter did not start');
}

async function click(role, nameRe, timeout = 30000) {
  const target = page.getByRole(role, { name: nameRe }).first();
  const end = Date.now() + timeout;
  // Flutter only puts what is on screen into its tree: scroll until it is.
  while (!(await target.count())) {
    if (Date.now() > end) throw new Error('not found: ' + nameRe);
    await page.waitForTimeout(300);
  }
  await target.click();
}

try {
  const t0 = Date.now();
  await page.goto(url);
  await enableSemantics();
  step(`app started in ${Date.now() - t0} ms`);
  log.loadMillis = Date.now() - t0;
  if (!url.includes('session=')) await click('button', /Spieler-Ansicht/);
  const field = page.getByRole('textbox', { name: /Name/ }).first();
  await field.waitFor({ timeout: 30000 });
  if (device?.hasTouch) {
    const box = await field.boundingBox();
    await page.touchscreen.tap(box.x + box.width / 2, box.y + box.height / 2);
  } else {
    await field.click();
  }
  await page.waitForTimeout(500);
  await page.keyboard.type(name, { delay: 30 });
  await click('button', /Teamauswahl/);
  await click('button', /Spiel beitreten/);
  step('joined');
  log.joinedAt = Date.now() - log.started;
} catch (e) {
  log.errors.push('join: ' + e);
  await page.screenshot({ path: out.replace(/\.json$/, '-join.png') });
  step('join failed');
}
const end = Date.now() + Number(seconds) * 1000;
let n = 0;
const reloadAt = Number(process.env.RELOAD_AT ?? 0) * 1000;
let reloaded = false;
while (Date.now() < end) {
  if (reloadAt && !reloaded && Date.now() - log.started > reloadAt) {
    reloaded = true;
    const before = log.samples.at(-1)?.stats ?? null;
    step('reload');
    const t = Date.now();
    await page.reload();
    await enableSemantics();
    log.reload = { before, millis: Date.now() - t };
    step(`reloaded in ${Date.now() - t} ms`);
  }
  await sample();
  if (n++ % 5 === 0) await page.screenshot({ path: out.replace(/\.json$/, '.png') }).catch(() => {});
  await page.waitForTimeout(3000);
}
await page.screenshot({ path: out.replace(/\.json$/, '.png') });
await sample();
save();
await browser.close();
