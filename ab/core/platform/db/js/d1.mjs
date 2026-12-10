function d1Executor(db) {
  return {
    async run(text, values) {
      const result = await db.prepare(text).bind(...values).run();
      return result.meta.changes;
    },
    first(text, values) {
      return db.prepare(text).bind(...values).first();
    },
  };
}

export function d1Store(createStore) {
  return (env, use) => use(env.DB && createStore(d1Executor(env.DB)));
}
