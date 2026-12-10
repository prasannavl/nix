import { Database } from "bun:sqlite";
import { isAbsolute } from "node:path";

export function openBunSqlite(path) {
  if (typeof path !== "string" || !isAbsolute(path)) throw new Error("Expected an absolute SQLite path");
  // Only the provisioning step may create the file. Catch missing bind mounts on startup.
  const db = new Database(path, { create: false, strict: true });
  // Allow short-lived writers in other processes to finish before reporting a busy database.
  db.run("PRAGMA busy_timeout = 1000");
  return {
    run(sql, values) { return db.query(sql).run(...values).changes; },
    first(sql, values) { return db.query(sql).get(...values); },
    close() { db.close(); },
  };
}
