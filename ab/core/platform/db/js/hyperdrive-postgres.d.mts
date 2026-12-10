import type { PostgresQuery, WorkerStore } from "./types.js";

interface HyperdriveConnection {
  readonly host: string;
  readonly port: number;
  readonly user: string;
  readonly password: string;
  readonly database: string;
}

export function hyperdriveStore<Store>(createStore: (query: PostgresQuery) => Store):
  WorkerStore<{ HYPERDRIVE?: HyperdriveConnection }, Store>;
