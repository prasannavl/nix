import { Client } from "pg";

// Own one lazy pg client per Worker invocation. Hyperdrive pools at the origin.
async function withRequestPostgres(binding, handle) {
  let client;
  let connected;
  let closing = false;

  async function query(text, values) {
    if (!client) {
      // Preserve opaque credentials, including characters reserved in URLs.
      // Hyperdrive owns TLS to the origin. This socket is local to the binding.
      const { host, port, user, password, database } = binding;
      client = new Client({
        host, port, user, password, database, ssl: false,
        connectionTimeoutMillis: 4000, query_timeout: 6000,
      });
      // pg emits an error outside a query if the server disconnects between writes.
      client.on("error", () => {
        if (!closing) console.error("PostgreSQL connection lost");
      });
      connected = client.connect();
    }
    await connected;
    return client.query(text, values);
  }

  try {
    return await handle(query);
  } finally {
    // end() destroys a busy connection after a read timeout. workerd also closes
    // sockets at request completion. A lost close reply must not hold the response.
    closing = true;
    if (client) void client.end().catch(() => console.error("PostgreSQL close failed"));
  }
}

export function hyperdriveStore(createStore) {
  return (env, use) => env.HYPERDRIVE
    ? withRequestPostgres(env.HYPERDRIVE, query => use(createStore(query)))
    : use(undefined);
}
