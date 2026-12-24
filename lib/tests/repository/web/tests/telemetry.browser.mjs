// Optional real-browser qualification; run against a disposable local origin.
// PLAYWRIGHT_MODULE points to Playwright; CHROME can select a full Chrome binary.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { setTimeout as sleep } from "node:timers/promises";

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || "playwright");
const script = await readFile(
  new URL("../solid-static/telemetry.mjs", import.meta.url),
);
const accepted = [];
let rejectNext = false;
let rejected = 0;
const server = createServer((request, response) => {
  if (request.url === "/telemetry.mjs") {
    response.writeHead(200, { "Content-Type": "text/javascript" });
    response.end(script);
  } else if (
    request.url === "/_telemetry/pageviews" && request.method === "POST"
  ) {
    const events = JSON.parse(request.headers["x-telemetry-batch"]);
    assert(events.length <= 16);
    assert(!request.headers.cookie);
    if (rejectNext) {
      rejectNext = false;
      rejected++;
      response.writeHead(429, { "Retry-After": "1" });
    } else {
      accepted.push(...events);
      response.writeHead(204, { "Cache-Control": "no-store" });
    }
    response.end();
  } else {
    response.writeHead(200, { "Content-Type": "text/html" });
    response.end(
      `<!doctype html><title>Telemetry fixture</title><script type="module">
      import {createPageviews} from '/telemetry.mjs';
      const telemetry = createPageviews(['/az','/az/why','/az/how']);
      telemetry.start(location.pathname);
      window.navigate = path => {
        history.pushState({}, '', path);
        telemetry.navigate(location.pathname);
      };
      window.readQueue = async () => {
        const db = await new Promise((resolve, reject) => {
          const r = indexedDB.open('abird.telemetry',1);
          r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error);
        });
        try {
          return await new Promise((resolve,reject) => {
            const r = db.transaction('pageviews','readonly').objectStore('pageviews').getAll();
            r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error);
          });
        } finally { db.close(); }
      };
      window.addEventListener('pageshow', e => window.restored = e.isTrusted && e.persisted);
    </script>`,
    );
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
let browser;
const until = async (condition, description) => {
  for (let i = 0; i < 240; i++) {
    if (await condition()) return;
    await sleep(100);
  }
  throw new Error(`Timed out: ${description}`);
};
try {
  browser = await chromium.launch({
    // Use the full browser; the default headless shell can reload on Back.
    executablePath: process.env.CHROME || chromium.executablePath(),
    ignoreDefaultArgs: ["--disable-back-forward-cache"],
    args: ["--no-sandbox", "--disable-dev-shm-usage"],
  });
  const context = await browser.newContext({
    screen: { width: 390, height: 844 },
    viewport: { width: 360, height: 700 },
    deviceScaleFactor: 3,
  });
  let page = await context.newPage();
  await page.goto(origin + "/az", {
    referer: "https://example.test/private?token=ignored",
  });
  await page.waitForFunction(() => typeof window.navigate === "function");
  await until(() => accepted.length === 1, "initial presentation");
  assert.equal(accepted[0][0], "/az");
  assert.deepEqual(accepted[0].slice(2), ["https://example.test", 390]);
  await until(
    async () => (await page.evaluate(() => window.readQueue())).length === 0,
    "initial ack",
  );
  await context.setOffline(true);
  await page.evaluate(() => {
    window.navigate("/az/why");
    window.navigate("/az/why#section");
    window.navigate("/az/how");
    window.navigate("/az/how");
  });
  await until(
    async () => (await page.evaluate(() => window.readQueue())).length === 2,
    "offline queue",
  );
  const queued = await page.evaluate(() => window.readQueue());
  assert.deepEqual(queued.map((row) => row.path), ["/az/why", "/az/how"]);
  assert(queued.every((row) => !row.referrer && row.width === 390));
  assert.equal(accepted.length, 1);
  await page.close(); // The outbox must survive the document.
  await context.setOffline(false);
  rejectNext = true;
  page = await context.newPage();
  await page.addInitScript(() => {
    Object.defineProperty(window.screen, "width", { value: 1920 });
  });
  await page.goto(origin + "/az");
  await page.waitForFunction(() => typeof window.navigate === "function");
  await until(() => rejected === 1, "collector admission backoff");
  await until(
    () => accepted.length === 4,
    "offline replay and new presentation",
  );
  assert.deepEqual(accepted.map((event) => event[0]), [
    "/az",
    "/az/why",
    "/az/how",
    "/az",
  ]);
  assert.deepEqual(accepted.slice(1).map((event) => event.slice(2)), [
    [390], [390], [1920],
  ]);
  assert.deepEqual(
    accepted.slice(1, 3).map((event) => event[1]),
    queued.map((row) => row.time),
  );
  await until(
    async () => (await page.evaluate(() => window.readQueue())).length === 0,
    "drained outbox",
  );
  // /other is untracked but runs telemetry: both documents use the same lock.
  await page.goto(origin + "/other");
  await page.evaluate(() => history.back());
  await until(() => page.url() === origin + "/az", "history restoration");
  await until(
    () => page.evaluate(() => window.restored === true),
    "native persisted pageshow on back (not a reload)",
  );
  // No reload, online event or extra navigation to kick the outbox.
  await until(() => accepted.length === 5, "delivery after BFCache restore");
  assert.deepEqual(accepted.at(-1).slice(2), [1920]);
  assert.equal(accepted.at(-1)[0], "/az");
  await until(
    async () => (await page.evaluate(() => window.readQueue())).length === 0,
    "restored presentation acknowledged",
  );
  // Only now go forward: delivery must not depend on resuming or evicting
  // the competing document and thereby releasing its lock.
  await page.evaluate(() => history.forward());
  await until(() => page.url() === origin + "/other", "forward navigation");
  await until(
    () => page.evaluate(() => window.restored === true),
    "departing telemetry client remained in BFCache",
  );
  console.log(
    "PASS: initial, minimized referrer, SPA/hash deduplication, IndexedDB offline replay after close, 429 retry, native BFCache restore and delivery",
  );
} finally {
  await browser?.close();
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
}
