import { request } from 'node:http';

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const isUuid = value => typeof value === 'string' && uuid.test(value);

// Umami 3.5.0 also returns 200 for ignored bots. Never retain its session/cache values.
async function acknowledged(response) {
  try {
    if (response.statusCode !== 200) return false;
    const chunks = [];
    let size = 0;
    for await (const chunk of response) {
      size += chunk.length;
      if (size > 8192) return false;
      chunks.push(chunk);
    }
    const ack = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    return typeof ack?.cache === 'string' && ack.cache.length > 0 &&
      isUuid(ack.sessionId) && isUuid(ack.visitId);
  } finally {
    response.destroy();
  }
}

export function sendEvent(address, port, body) {
  return new Promise((resolve, reject) => {
    // Numeric private listener from the service declaration; no proxy, redirects or retries.
    const req = request({
      hostname: address, port, path: '/api/send', method: 'POST', agent: false,
      signal: AbortSignal.timeout(2000),
      headers: { 'Content-Type': 'application/json', 'User-Agent': 'Abird/1.0 (application events)' },
    }, res => acknowledged(res).then(resolve, reject));
    // A 101 hands us the socket instead of invoking the response callback.
    req.once('upgrade', (_res, socket) => {
      socket.destroy();
      resolve(false);
    });
    req.on('error', reject);
    req.end(body);
  });
}

// Only the normalized, explicitly published product-event envelope.
export function createSender({ address, port, hostname, websiteId }, deliver = sendEvent) {
  return ({ name, path, data }) => deliver(address, port, JSON.stringify({
    type: 'event',
    payload: { website: websiteId, name, url: path, hostname, ...(data ? { data } : {}) },
  }));
}
