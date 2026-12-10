import type { PostgresQuery } from "./types.js";

export function openBunPostgres(
  uri: string | undefined,
  options: {
    database: string;
    user: string;
    max: number;
    acquireTimeoutMs: number;
    requireSslMode?: boolean;
    allowLoopbackPlaintext?: boolean;
  },
): { query: PostgresQuery; close(): Promise<void> };
