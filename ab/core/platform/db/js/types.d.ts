export type PostgresQuery = (text: string, values: unknown[]) => Promise<{
  rows: Record<string, unknown>[];
  rowCount: number | null;
}>;

type SqliteParameter = string | number | null;
export interface SqliteExecutor {
  run(text: string, values: readonly SqliteParameter[]): number | Promise<number>;
  first(text: string, values: readonly SqliteParameter[]):
    Record<string, unknown> | null | Promise<Record<string, unknown> | null>;
}

export type WorkerStore<Bindings, Store> =
  <T>(env: Bindings, use: (store: Store | undefined) => T | Promise<T>) => T | Promise<T>;
