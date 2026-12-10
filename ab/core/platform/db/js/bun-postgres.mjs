import { SQL } from "bun";
import { readFileSync } from "node:fs";
import { isAbsolute } from "node:path";

function connectionOptions(uri, { database, user, requireSslMode, allowLoopbackPlaintext }) {
  let url;
  try {
    url = new URL(uri);
  } catch {
    throw new Error("Invalid PostgreSQL URL");
  }

  const host = url.hostname.replace(/^\[|\]$/g, "");
  const params = url.searchParams;
  if (!["postgres:", "postgresql:"].includes(url.protocol) || !/^[a-z\d.:_-]+$/i.test(host) ||
      url.hash || decodeURIComponent(url.username) !== user || url.pathname !== "/" + database ||
      !url.password) {
    throw new Error("Expected a password-authenticated URL for the configured PostgreSQL writer");
  }
  for (const key of params.keys()) {
    if (!["sslmode", "sslrootcert"].includes(key) || params.getAll(key).length !== 1) {
      throw new Error("Unsupported PostgreSQL URL option");
    }
  }

  const mode = params.get("sslmode") ?? (requireSslMode ? null : "verify-full");
  const root = params.get("sslrootcert");
  let tls;
  if (mode === "verify-full") {
    if (root !== null && !isAbsolute(root)) throw new Error("sslrootcert must be an absolute path");
    tls = { rejectUnauthorized: true, ca: root === null ? undefined : readFileSync(root, "utf8") };
  } else if (mode === "disable" && allowLoopbackPlaintext && root === null &&
             ["127.0.0.1", "::1", "localhost"].includes(host)) {
    tls = false;
  } else {
    throw new Error("Verified database TLS required");
  }
  // Pin the validated URL, database and port over ambient PG* options.
  params.delete("sslrootcert");
  params.set("sslmode", mode);
  return { url, tls, database, port: Number(url.port || 5432) };
}

export function openBunPostgres(uri, options) {
  const { url, ...settings } = connectionOptions(uri, options);
  const { max, acquireTimeoutMs } = options;
  let connected = false;
  const pool = new SQL(url, {
    ...settings, max,
    idleTimeout: 10,
    connectionTimeout: acquireTimeoutMs / 1000,
    connection: { options: "", statement_timeout: "5000" },
    onclose(error) {
      if (connected && error && error.code !== "ERR_POSTGRES_IDLE_TIMEOUT") {
        connected = false;
        console.error("PostgreSQL connection lost");
      }
    },
  });

  async function query(text, values) {
    const connection = await pool.reserve({ signal: AbortSignal.timeout(acquireTimeoutMs) });
    let deadline;
    try {
      const pending = connection.unsafe(text, values);
      // A lost reply can outlast the server-side statement timeout.
      deadline = setTimeout(() => {
        pending.cancel();
        void connection.close({ timeout: 0 }).catch(() => console.error("PostgreSQL close failed"));
      }, 6000);
      const rows = await pending;
      connected = true;
      return { rows, rowCount: rows.count };
    } finally {
      clearTimeout(deadline);
      await connection.release();
    }
  }

  return {
    query,
    close() {
      connected = false;
      return pool.close();
    },
  };
}
