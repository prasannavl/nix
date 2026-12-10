import { channel } from 'node:diagnostics_channel';

export const productEvents = channel('abird.analytics.events');

const namePattern = /^[a-z][a-z0-9_-]*(?:\.[a-z][a-z0-9_-]*)*$/;
const propertyPattern = /^[a-z][a-z0-9_-]{0,49}$/;
const pathPattern = /^\/(?:[A-Za-z0-9_-][A-Za-z0-9._-]*\/)*[A-Za-z0-9_-]?[A-Za-z0-9._-]*$/;

function normalize(event, keys) {
  const name = event?.name;
  if (typeof name !== 'string' || name.length > 50 || !namePattern.test(name)) return null;
  const path = event.path ?? '/';
  if (typeof path !== 'string' || path.length > 512 || !pathPattern.test(path) ||
      path.split('/').some(part => part === '.' || part === '..')) return null;
  const data = Object.create(null);
  // Only configured scalar properties. Never enumerate or forward the published object.
  for (const key of keys) {
    if (!Object.hasOwn(event.data ?? {}, key)) continue;
    const value = event.data[key];
    if (typeof value === 'boolean' || (typeof value === 'number' && Number.isFinite(value)) ||
        (typeof value === 'string' && value.isWellFormed() && Buffer.byteLength(value) <= 128 &&
          !/[\u0000-\u001f\u007f]/u.test(value))) data[key] = value;
  }
  return { name, path, ...(Object.keys(data).length ? { data } : {}) };
}

// One bounded in-flight budget per destination across all event names.
export function subscribeEvents({ events = [], properties = [], label }, send) {
  const exact = new Set(events.filter(name => !name.endsWith('.*')));
  const prefixes = events.filter(name => name.endsWith('.*')).map(name => name.slice(0, -1));
  const all = events.length === 0 || exact.has('*');
  const keys = [...new Set(properties)].filter(key => propertyPattern.test(key)).slice(0, 16);
  let pending = 0, unconfirmed = 0;
  const missed = () => {
    if (++unconfirmed !== 1) return;
    setTimeout(() => {
      console.warn(`Analytics ${label}: ${unconfirmed} unconfirmed or dropped`);
      unconfirmed = 0;
    }, 60_000).unref();
  };
  const receive = async event => {
    try {
      if (!all && !(exact.has(event?.name) ||
          (typeof event?.name === 'string' && prefixes.some(prefix => event.name.startsWith(prefix))))) return;
      if (pending >= 4) return missed();
      const payload = normalize(event, keys);
      if (!payload) return missed();
      pending++;
      try {
        if (!await send(payload)) missed();
      } finally {
        pending--;
      }
    } catch {
      missed();
    }
  };
  productEvents.subscribe(receive);
  return () => productEvents.unsubscribe(receive);
}
