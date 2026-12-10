import assert from 'node:assert/strict';
import { channel } from 'node:diagnostics_channel';
import { once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';
import { setImmediate as nextTurn } from 'node:timers/promises';
import { sendEvent, createSender } from '../adapters/umami/send-events.mjs';
const { subscribeEvents, productEvents } = await import(process.env.EVENT_CONSUMER_MODULE ??
  new URL('../event-consumer.mjs', import.meta.url));

const ids = ['1ba61e14-7763-4062-9109-f79280f0dc12', '2d765d5c-aa61-409e-b8be-05ef7ab5e94e'];
const ack = JSON.stringify({ cache: 'fixture', sessionId: ids[0], visitId: ids[1] });

async function listen(t, handle) {
  const server = createServer(handle).listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => { server.closeAllConnections(); return new Promise(ok => server.close(ok)); });
  return server.address().port;
}

test('only a collector receipt acknowledges a send; no retry or redirect', async t => {
  const replies = [
    [200, ack], [200, '{"beep":"boop"}'], [200, '{}'],
    [200, JSON.stringify({ cache: 'fixture', sessionId: [ids[0]], visitId: ids[1] })],
    [200, JSON.stringify({ cache: 'fixture', sessionId: ids[0], visitId: [ids[1]] })],
    [200, 'x'.repeat(9000)], [302, ''], [400, ''],
  ];
  let requests = 0;
  const port = await listen(t, (req, res) => {
    assert.equal(req.url, '/api/send');
    const [status, body] = replies[requests++];
    res.writeHead(status, status === 302 ? { Location: '/other' } : {}).end(body);
  });
  for (let i = 0; i < replies.length; i++) {
    assert.equal(await sendEvent('127.0.0.1', port, '{}'), i === 0);
  }
  assert.equal(requests, replies.length);
});

test('a 101 closes the upgraded socket, returns false, and permits the next send', {
  timeout: 5000,
}, async t => {
  const closed = Promise.withResolvers();
  let requests = 0;
  const port = await listen(t, (req, res) => {
    if (++requests !== 1) return res.end(ack);
    req.socket.once('close', closed.resolve);
    req.socket.write('HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: fixture\r\n\r\n');
  });
  assert.equal(await sendEvent('127.0.0.1', port, '{}'), false);
  await closed.promise;
  assert.equal(await sendEvent('127.0.0.1', port, '{}'), true);
  assert.equal(requests, 2);
});

test('a stalled collector cannot hold a delivery slot indefinitely', { timeout: 5000 }, async t => {
  const port = await listen(t, (_req, res) => { res.writeHead(200); res.write('{'); });
  await assert.rejects(sendEvent('127.0.0.1', port, '{}'));
});

test('all-event subscription forwards future names and only selected bounded properties', {
  timeout: 5000,
}, async t => {
  const received = [];
  let done;
  const delivered = new Promise(resolve => { done = resolve; });
  const port = await listen(t, async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    received.push(JSON.parse(Buffer.concat(chunks).toString('utf8')));
    assert.equal(req.url, '/api/send');
    assert.equal(req.headers.authorization, undefined);
    assert.equal(req.headers.cookie, undefined);
    res.end(ack);
    if (received.length === 2) done();
  });
  const unsubscribe = subscribeEvents({label: 'all', properties: ['backend', 'format', 'unsafe', 'invalid_unicode']},
    createSender({address: '127.0.0.1', port, hostname: 'site.test', websiteId: ids[0]}));
  t.after(unsubscribe);
  productEvents.publish({name: 'signup.created', path: '/api/early-access', email: 'ignored'});
  productEvents.publish({name: 'model.loaded', data: {backend: 'rocm', format: {bad: true}, unsafe: 'bad\u0000text', invalid_unicode: '\ud800', password: 'ignored'}});
  await delivered;
  received.sort((a, b) => a.payload.name.localeCompare(b.payload.name));
  assert.deepEqual(received, [
    {type: 'event', payload: {website: ids[0], name: 'model.loaded', url: '/', hostname: 'site.test', data: {backend: 'rocm'}}},
    {type: 'event', payload: {website: ids[0], name: 'signup.created', url: '/api/early-access', hostname: 'site.test'}},
  ]);
});

test('selectors, invalid paths, independent bounded destination budgets and sync errors', async t => {
  const attempts = [];
  const secondary = [];
  const waits = [];
  t.after(subscribeEvents({label: 'first', events: ['model.*']}, event => {
    attempts.push(event.name);
    return new Promise(resolve => waits.push(resolve));
  }));
  t.after(subscribeEvents({label: 'second', events: ['model.loaded', 'project.created']}, event => {
    secondary.push(event.name);
    return true;
  }));
  t.after(subscribeEvents({label: 'failure'}, () => { throw new Error('fixture'); }));
  productEvents.publish({name: 'model.loaded', path: '/?secret=value'});
  productEvents.publish({name: 'model.' + 'x'.repeat(45)});
  productEvents.publish({name: 'model.loaded', path: '//evil.test'});
  productEvents.publish({name: 'model.loaded', path: '/x/../secret'});
  for (let i = 0; i < 5; i++) {
    productEvents.publish({name: 'model.loaded'});
    await nextTurn();
  }
  productEvents.publish({name: 'project.created'});
  assert.equal(attempts.length, 4);
  assert.deepEqual(secondary, [...Array(5).fill('model.loaded'), 'project.created']);
  waits[0](false);
  await nextTurn();
  productEvents.publish({name: 'model.unloaded'});
  assert.equal(attempts.length, 5);
  waits.forEach(resolve => resolve(true));
});
