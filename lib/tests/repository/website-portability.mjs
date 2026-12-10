import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const [release, harness] = process.argv.slice(2);
const { withPackagedWorker } = await import(harness);
const configPath = join(release, 'wrangler.json');
const { d1_databases } = JSON.parse(await readFile(configPath, 'utf8'));

await withPackagedWorker({ require: createRequire(import.meta.url), configPath }, async worker => {
  for (const { binding, migrations_dir } of d1_databases) {
    const db = await worker.getD1Database(binding);
    const schema = await readFile(join(release, migrations_dir, '0001.sql'), 'utf8');
    await db.prepare(schema).run();
  }

  const origin = await worker.ready;
  const request = (path, method = 'GET') => fetch(new URL(path, origin), { method });
  const count = async (path, method) => {
    const response = await request(path, method);
    assert.equal(response.status, 200, path);
    return response.json();
  };
  assert.equal(await count('/api/current', 'POST'), 1);
  assert.equal(await count('/api/archive'), 0);
  assert.equal(await count('/api/current'), 1);
  // Isolation alone would also pass if the router swapped the two bindings.
  const current = await worker.getD1Database('CURRENT');
  assert.equal(await current.prepare('select message from notes').first('message'), 'ok');

  assert.equal((await request('/api/missing')).status, 404);
  // Asset-first HTTP alone wouldn't exercise the router's ASSETS fallback.
  const router = await worker.getWorker();
  assert.equal(await (await router.fetch(new URL('/', origin).href)).text(), 'notes');
});
