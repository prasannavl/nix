import type { SqliteExecutor, WorkerStore } from "./types.js";

interface D1Binding {
  prepare(text: string): {
    bind(...values: unknown[]): {
      first(): Promise<Record<string, unknown> | null>;
      run(): Promise<{ meta: { changes: number } }>;
    };
  };
}

export function d1Store<Store>(createStore: (db: SqliteExecutor) => Store):
  WorkerStore<{ DB?: D1Binding }, Store>;
