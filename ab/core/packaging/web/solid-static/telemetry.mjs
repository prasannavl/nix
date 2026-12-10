// Browser-observed pageviews. The origin owns route validation and delivery;
// this outbox is best-effort, bounded, and contains no persistent visitor ID.
const ENDPOINT = "/_telemetry/pageviews";
const CAPACITY = 256;
const BATCH_SIZE = 16;
const BATCH_BYTES = 4096;
const MAX_AGE = 86400;
const FLUSH_DELAY = 5000;
const LOCK = "abird.telemetry.flush";
const now = () => Math.floor(Date.now() / 1000);

function entryReferrer() {
  try {
    const url = new URL(document.referrer);
    if (
      !["http:", "https:"].includes(url.protocol) || url.username ||
      url.password ||
      url.origin === location.origin || url.origin.length > 253
    ) return "";
    return /^https?:\/\/[a-zA-Z0-9.:[\]-]+$/.test(url.origin) ? url.origin : "";
  } catch {
    return "";
  }
}

function encode(rows) {
  return JSON.stringify(rows.map((row) => {
    const event = [row.path, row.time];
    if (row.referrer) event.push(row.referrer);
    if (row.width) event.push(row.width);
    return event;
  }));
}

function openOutbox() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open("abird.telemetry", 1);
    request.onupgradeneeded = () =>
      request.result.createObjectStore("pageviews", {
        keyPath: "id",
        autoIncrement: true,
      });
    request.onsuccess = () => {
      const db = request.result;
      db.onversionchange = () => db.close();
      resolve(db);
    };
    request.onerror = request.onblocked = () =>
      reject(new Error("Telemetry storage unavailable"));
  });
}

function requestResult(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function transaction(db, mode, run) {
  const tx = db.transaction("pageviews", mode);
  const done = new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onabort = tx.onerror = () => reject(tx.error);
  });
  // Observe the transaction rejection even when an individual request fails.
  const result = Promise.resolve().then(() => run(tx.objectStore("pageviews")));
  const [value] = await Promise.all([result, done]);
  return value;
}

function expired(row) {
  return row.time < now() - MAX_AGE || row.time > now() + 60;
}

function createOutbox() {
  let database;
  let memory = [];
  let sequence = 0;
  const store = async () => {
    database ??= openOutbox().catch(() => null);
    return database;
  };
  const pruneMemory = () => {
    memory = memory.filter((row) => !expired(row)).slice(-CAPACITY);
  };
  const remove = async (ids) => {
    const db = await store();
    if (db) {
      try {
        await transaction(
          db,
          "readwrite",
          (objectStore) =>
            Promise.all(
              ids.filter((id) => typeof id === "number").map((id) =>
                requestResult(objectStore.delete(id))
              ),
            ),
        );
      } catch {
        // Lost acknowledgements can cause duplicates. Never block the UI.
      }
    }
    const removed = new Set(ids);
    memory = memory.filter((row) => !removed.has(row.id));
  };
  return {
    async add(path, referrer) {
      const row = { path, time: now(), ...(referrer ? { referrer } : {}) };
      // CSS screen pixels at presentation, not viewport or upload-time size.
      const width = window.screen?.width;
      if (Number.isInteger(width) && width > 0 && width <= 32767) {
        row.width = width;
      }
      const db = await store();
      if (db) {
        try {
          await transaction(db, "readwrite", async (objectStore) => {
            await requestResult(objectStore.add(row));
            const rows = await requestResult(objectStore.getAll());
            const excess = Math.max(0, rows.length - CAPACITY);
            await Promise.all(
              rows.filter((item, i) => i < excess || expired(item))
                .map((item) => requestResult(objectStore.delete(item.id))),
            );
          });
          return;
        } catch {
          // Quota and denied storage fall back to the document's bounded queue.
        }
      }
      memory.push({ ...row, id: `memory-${++sequence}` });
      pruneMemory();
    },
    async next() {
      const db = await store();
      let rows = [];
      if (db) {
        try {
          rows = await transaction(
            db,
            "readonly",
            (objectStore) => requestResult(objectStore.getAll()),
          );
        } catch {}
      }
      pruneMemory();
      const stale = rows.filter(expired);
      if (stale.length) await remove(stale.map((row) => row.id));
      const available = rows.filter((row) => !expired(row)).concat(memory);
      const selected = [];
      for (const row of available) {
        const candidate = [...selected, row];
        const encoded = encode(candidate);
        if (candidate.length > BATCH_SIZE || encoded.length > BATCH_BYTES) {
          break;
        }
        selected.push(row);
      }
      return selected;
    },
    remove,
  };
}

/** Attach once after hydration, pass only committed canonical routes. */
export function createPageviews(routes) {
  const known = new Set(routes);
  let path;
  let needsPresentation = false;
  let referrer = "";
  let disposed = false;
  let disabled = false;
  let flushing = false;
  let timer;
  let retryDelay = FLUSH_DELAY;
  let nextAttempt = 0;
  const outbox = createOutbox();

  function schedule(delay = FLUSH_DELAY) {
    if (disposed || disabled || !navigator.onLine) return;
    const wait = Math.max(delay, nextAttempt - Date.now());
    // Do not postpone an already armed deadline on another navigation.
    if (timer !== undefined) return;
    timer = setTimeout(() => {
      timer = undefined;
      void flush();
    }, wait);
  }

  async function send() {
    const rows = await outbox.next();
    if (!rows.length || disposed || disabled) return;
    try {
      const response = await fetch(ENDPOINT, {
        method: "POST",
        headers: {
          "X-Telemetry-Batch": encode(rows),
        },
        credentials: "omit",
        cache: "no-store",
        redirect: "error",
        referrerPolicy: "no-referrer",
        keepalive: true,
        signal: AbortSignal.timeout(10000),
      });
      if (
        response.status === 204 || [400, 413, 431].includes(response.status)
      ) {
        // Rejected malformed batches cannot become valid on retry.
        await outbox.remove(rows.map((row) => row.id));
        retryDelay = FLUSH_DELAY;
        nextAttempt = Date.now() + 1000;
        schedule(1000);
        return;
      }
      if ([403, 404, 405].includes(response.status)) {
        // An origin without an enabled intake must not cause repeated requests.
        disabled = true;
        return;
      }
      const retry = response.headers.get("Retry-After");
      const seconds = retry && /^\d+$/.test(retry) ? Number(retry) * 1000 : 0;
      nextAttempt = Date.now() +
        Math.max(retryDelay, Math.min(86400000, seconds));
    } catch {
      nextAttempt = Date.now() + retryDelay;
    }
    retryDelay = Math.min(120000, retryDelay * 2);
    schedule();
  }

  async function flush() {
    if (disposed || disabled || flushing || !navigator.onLine) return;
    if (Date.now() < nextAttempt) {
      schedule(0);
      return;
    }
    flushing = true;
    try {
      if (navigator.locks) {
        await navigator.locks.request(
          LOCK,
          { ifAvailable: true },
          async (lock) => {
            if (lock) await send();
            else schedule();
          },
        );
      } else {
        await send();
      }
    } catch {
      schedule();
    } finally {
      flushing = false;
    }
  }

  function present() {
    if (
      !needsPresentation || disposed || disabled ||
      document.visibilityState !== "visible" || document.prerendering
    ) return;
    needsPresentation = false;
    if (known.has(path)) {
      void outbox.add(path, referrer).then(() => schedule()).catch(() => {});
    }
    referrer = "";
  }

  function navigate(route) {
    if (route === path) return;
    path = route;
    needsPresentation = known.has(path);
    present();
  }

  const restore = (event) => {
    if (event.persisted) {
      needsPresentation = known.has(path);
      present();
    }
    schedule(0);
  };
  const online = () => schedule(0);
  const depart = (event) => {
    if (timer !== undefined) clearTimeout(timer);
    timer = undefined;
    // A lock requested here can be granted to a frozen document and stall
    // delivery in the active one. pageshow schedules the drain on restore.
    if (!event.persisted) void flush();
  };

  return {
    start(route) {
      document.addEventListener("visibilitychange", present);
      document.addEventListener("prerenderingchange", present);
      window.addEventListener("pageshow", restore);
      window.addEventListener("pagehide", depart);
      window.addEventListener("online", online);
      referrer = entryReferrer();
      navigate(route);
      schedule(0); // Drain retained events even if this presentation is hidden.
    },
    navigate,
    stop() {
      disposed = true;
      if (timer !== undefined) clearTimeout(timer);
      document.removeEventListener("visibilitychange", present);
      document.removeEventListener("prerenderingchange", present);
      window.removeEventListener("pageshow", restore);
      window.removeEventListener("pagehide", depart);
      window.removeEventListener("online", online);
    },
  };
}
