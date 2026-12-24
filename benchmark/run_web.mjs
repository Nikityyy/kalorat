// Serves a web build of benchmark/main.dart, runs it in Chromium with a camera
// picture, product database and AI of its own, and prints the times.
//
//   node benchmark/run_web.mjs [build/web] [cpu slowdown] [folder with photos]
//
// ONLY=gallery,camera runs those parts alone. LOOK=<folder> takes pictures of
// the screens in place of the times.
import { createServer } from 'node:http';
import { mkdir, readFile, rm, mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';
import { chromium } from 'playwright-core';

const [web = 'build/web', slowdown = '4', files] = process.argv.slice(2);
const photos = new Map();
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.png': 'image/png', '.ttf': 'font/ttf' };
const server = createServer(async (req, res) => {
  const path = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  const photo = path.startsWith('/bench/') && path.slice(7);
  const file = photo ? join(files ?? '', photo) : join(web, path === '/' ? 'index.html' : path);
  try {
    const body = photos.get(photo) ?? (await readFile(file));
    res.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream', 'cache-control': 'max-age=3600' }).end(body);
  } catch {
    res.writeHead(404).end();
  }
}).listen(0);
await new Promise((r) => server.once('listening', r));
const url = `http://localhost:${server.address().port}/`;

const answer = JSON.stringify({
  meal_name: 'Pasta', uncertainty_note: '', detected_quantity: 1, detected_unit: 'serving', confidence_score: 0.8,
  items: [{ name: 'Pasta', ref: 'other', grams: 250, grams_min: 200, grams_max: 300, kcal_per_100g: 150, protein_per_100g: 5, carbs_per_100g: 28, fats_per_100g: 2, confidence: 0.8, assumption: '' }],
});
const sse = `data: ${JSON.stringify({ candidates: [{ content: { parts: [{ text: answer }] } }] })}\n\n`;
const product = (code) => ({ code, product_name: `Found product ${code}`, brands: 'Brand', quantity: '500 g', serving_quantity: 50, nutriments: { 'energy-kcal_100g': 250, proteins_100g: 8, carbohydrates_100g: 40, fat_100g: 6 } });
const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

const profile = await mkdtemp(join(tmpdir(), 'kalorat-bench-'));
const context = await chromium.launchPersistentContext(profile, {
  headless: true, channel: 'chromium', viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, serviceWorkers: 'block', permissions: ['camera'],
  args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--enable-gpu', '--use-angle=d3d11', '--ignore-gpu-blocklist'],
});
try {
  await context.route('**/generativelanguage.googleapis.com/**', (r) => r.fulfill({ status: 200, headers: { ...cors, 'content-type': 'text/event-stream' }, body: r.request().method() === 'OPTIONS' ? '' : sse }));
  // The real database answered in 160 ms on a warm connection, its search in 340.
  await context.route('**/world.openfoodfacts.org/**', async (r) => {
    await wait(160);
    const code = new URL(r.request().url()).pathname.split('/').pop();
    await r.fulfill({ json: { status: 1, product: product(code) }, headers: cors });
  });
  await context.route('**/search.openfoodfacts.org/**', async (r) => {
    await wait(340);
    await r.fulfill({ json: { hits: Array.from({ length: 20 }, (_, i) => product(String(5000000000000 + i))) }, headers: cors });
  });
  await context.addInitScript(cameraOfTheBenchmark);

  const page = context.pages()[0] ?? (await context.newPage());
  let seen;
  const told = (prefix) => new Promise((r) => { seen = (text) => text.startsWith(prefix) && r(text.slice(prefix.length)); });
  page.on('console', (m) => {
    const text = m.text();
    if (text.startsWith('BENCH_FAIL') || process.env.VERBOSE) console.error(text);
    seen?.(text);
  });
  page.on('pageerror', (e) => console.error('page:', e.message));
  if (!files) await makePhotos(page);
  let done = told('BENCH_SEEDED');
  await page.goto(url);
  await done;
  if (process.env.LOOK) await look(page, process.env.LOOK);
  const client = await context.newCDPSession(page);
  await client.send('Emulation.setCPUThrottlingRate', { rate: Number(slowdown) });
  const starts = [];
  const only = process.env.ONLY;
  for (let i = 0; i < (only ? 1 : 4); i++) {
    done = told('BENCH_START ');
    await page.goto('about:blank');
    await page.goto(only ? `${url}?only=${only}` : url);
    starts.push(Math.round(Number(await done)));
  }
  done = told('BENCH {');
  if (process.env.SHOT) setInterval(() => page.screenshot({ path: process.env.SHOT }).catch(() => {}), 4000).unref();
  const results = JSON.parse('{' + (await done));
  starts.shift(); // filled the cache
  if (!only) results.app_start = { ms: starts.sort((a, b) => a - b)[1], all: starts };
  console.log(JSON.stringify(results, null, 1));
} finally {
  await context.close();
  await rm(profile, { recursive: true, force: true }).catch(() => {});
  server.close();
}

// Five photos as big as a phone's and six as small as the app keeps them.
async function makePhotos(page) {
  const wanted = [
    ...Array.from({ length: 5 }, (_, i) => [`camera_${i}.jpg`, 3024, 4032]),
    ...Array.from({ length: 6 }, (_, i) => [`stored_${i}.jpg`, 1200, 1600]),
  ];
  for (const [name, width, height] of wanted) {
    const base64 = await page.evaluate(async ([w, h, seed]) => {
      const canvas = new OffscreenCanvas(w, h);
      const g = canvas.getContext('2d');
      let n = seed;
      const random = () => (n = (n * 16807) % 2147483647) / 2147483647;
      for (let i = 0; i < 6000; i++) {
        g.fillStyle = `hsl(${random() * 90} 45% ${20 + random() * 60}%)`;
        g.beginPath();
        g.arc(random() * w, random() * h, (random() * w) / 20, 0, 7);
        g.fill();
      }
      const bytes = new Uint8Array(await (await canvas.convertToBlob({ type: 'image/jpeg', quality: 0.85 })).arrayBuffer());
      let text = '';
      for (let i = 0; i < bytes.length; i += 32768) text += String.fromCharCode(...bytes.subarray(i, i + 32768));
      return btoa(text);
    }, [width, height, wanted.findIndex((p) => p[0] === name) + 1]);
    photos.set(name, Buffer.from(base64, 'base64'));
  }
}

// Pictures of the main screens in light and dark, to look at after a change.
async function look(page, folder) {
  await mkdir(folder, { recursive: true });
  const tabs = { today: 75, camera: 195, progress: 315 };
  for (const colorScheme of ['light', 'dark']) {
    await page.emulateMedia({ colorScheme });
    await page.goto(url + '?look');
    await wait(5000);
    const shoot = async (name) => {
      await wait(900);
      await page.screenshot({ path: join(folder, `${name}-${colorScheme}.png`) });
    };
    const scroll = async (name, times) => {
      for (let i = 1; i <= times; i++) {
        await page.mouse.move(195, 420);
        await page.mouse.wheel(0, 620);
        await shoot(`${name}-${i + 1}`);
      }
    };
    await shoot('camera');
    await page.mouse.click(tabs.today, 788);
    await shoot('today-1');
    await scroll('today', 2);
    await page.mouse.click(tabs.progress, 788);
    await shoot('progress-1');
    await scroll('progress', 3);
    await page.mouse.wheel(0, -4000);
    await wait(600);
    await page.mouse.click(358, 30);
    await shoot('settings-1');
    await scroll('settings', 3);
  }
  await context.close();
  process.exit();
}

// A picture of a table as the camera, with a barcode in it when asked.
function cameraOfTheBenchmark() {
  const L = ['0001101', '0011001', '0010011', '0111101', '0100011', '0110001', '0101111', '0111011', '0110111', '0001011'];
  const P = ['LLLLLL', 'LLGLGG', 'LLGGLG', 'LLGGGL', 'LGLLGG', 'LGGLLG', 'LGGGLL', 'LGLGLG', 'LGLGGL', 'LGGLGL'];
  const flip = (s) => s.replace(/./g, (c) => (c === '1' ? '0' : '1'));
  const bars = (c) => '101' + [...c.slice(1, 7)].map((d, i) => (P[c[0]][i] === 'L' ? L[d] : [...flip(L[d])].reverse().join(''))).join('') + '01010' + [...c.slice(7)].map((d) => flip(L[d])).join('') + '101';
  let code = '';
  window.benchBarcode = (c) => { code = c; };
  if (!navigator.mediaDevices) return;
  const canvas = document.createElement('canvas');
  canvas.width = 1080;
  canvas.height = 1920;
  const g = canvas.getContext('2d');
  let n = 0;
  setInterval(() => {
    g.fillStyle = '#8a7a68';
    g.fillRect(0, 0, 1080, 1920);
    for (let i = 0; i < 40; i++) {
      g.fillStyle = `hsl(${i * 37} 40% 45%)`;
      g.fillRect((i * 197) % 1000, (i * 331 + n) % 1900, 90, 60);
    }
    n++;
    if (code) {
      g.fillStyle = '#fff';
      g.fillRect(220, 740, 640, 360);
      g.fillStyle = '#000';
      [...bars(code)].forEach((b, i) => b === '1' && g.fillRect(255 + i * 6, 780, 6, 280));
    }
  }, 33);
  navigator.mediaDevices.getUserMedia = async () => {
    // A phone camera takes a moment to open.
    await new Promise((r) => setTimeout(r, 250));
    const stream = canvas.captureStream(30);
    const track = stream.getVideoTracks()[0];
    track.getSettings = () => ({ deviceId: 'back', facingMode: 'environment', width: 1080, height: 1920 });
    track.getCapabilities = () => ({ facingMode: ['environment'] });
    return stream;
  };
  navigator.mediaDevices.enumerateDevices = async () => [{ kind: 'videoinput', deviceId: 'back', label: 'back', groupId: '' }];
}
