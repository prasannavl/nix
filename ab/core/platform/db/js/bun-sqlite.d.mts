import type { SqliteExecutor } from "./types.js";

export function openBunSqlite(path: string | undefined): SqliteExecutor & { close(): void };
