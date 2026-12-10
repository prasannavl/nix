// Disposable origin for packaged Worker tests. Only the fixture owner gets socket trust.
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

export async function withPostgres({ database, writer }, test) {
  for (const name of [database, writer]) {
    if (!/^[a-z][a-z0-9_]*$/.test(name)) throw new Error("Invalid fixture identifier");
  }
  const dir = await mkdtemp(join(tmpdir(), "worker-pg-"));
  const data = join(dir, "data");
  const env = { PATH: process.env.PATH, HOME: dir, LC_ALL: "C" };
  const run = (cmd, args, input) => execFileSync(cmd, args, {
    cwd: dir, env, input, encoding: "utf8", stdio: ["pipe", "pipe", "pipe"],
  }).trim();
  let running = false;
  try {
    run("initdb", ["-D", data, "-U", "fixture_owner", "--auth-local=trust", "--auth-host=scram-sha-256",
      "--no-locale", "--encoding=UTF8"]);
    const listener = createServer().listen(0, "127.0.0.1");
    await once(listener, "listening");
    const { port } = listener.address();
    await new Promise(resolve => listener.close(resolve));
    run("pg_ctl", ["-D", data, "-l", join(dir, "postgres.log"), "-o",
      `-h 127.0.0.1 -p ${port} -k .`, "-w", "start"]);
    running = true;
    const sql = (text, db = database) => run("psql", ["-XAtq", "-v", "ON_ERROR_STOP=1",
      "-h", data, "-p", String(port), "-U", "fixture_owner", "-d", db], text);
    const password = randomBytes(24).toString("hex") + "@:%/";
    sql(`CREATE DATABASE ${database}`, "postgres");
    sql(`CREATE ROLE ${writer} LOGIN PASSWORD '${password}';
         ALTER ROLE ${writer} IN DATABASE ${database} SET statement_timeout = '5s';`);
    const url = new URL(`postgresql://${writer}@127.0.0.1:${port}/${database}`);
    url.password = encodeURIComponent(password);
    return await test({ connectionString: url.href, sql });
  } finally {
    try {
      if (running) run("pg_ctl", ["-D", data, "-m", "immediate", "-w", "stop"]);
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }
}
