import { execFileSync } from "node:child_process";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { basename, dirname, extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// Run the exact upload and routing configuration, with storage isolated to this test.
export async function withPackagedWorker(options, test) {
  const { require, configPath, connectionString, handleRuntimeStdio } = options;
  const path = configPath instanceof URL ? fileURLToPath(configPath) : resolve(configPath);
  const wrangler = require("wrangler");
  const packagePath = require.resolve("wrangler/package.json");
  const cli = join(dirname(packagePath), require(packagePath).bin.wrangler);
  const { Miniflare } = createRequire(packagePath)("miniflare");
  const config = wrangler.unstable_readConfig({ config: path });
  if (connectionString) {
    const uri = new URL(connectionString);
    if (!["postgres:", "postgresql:"].includes(uri.protocol) ||
        !["127.0.0.1", "[::1]", "localhost"].includes(uri.hostname)) {
      throw new Error("Packaged Worker tests require a loopback PostgreSQL fixture");
    }
    if (config.hyperdrive.length !== 1) throw new Error("Expected one packaged Hyperdrive binding");
    config.hyperdrive[0].localConnectionString = connectionString;
  } else if (config.hyperdrive.length) {
    throw new Error("Packaged Hyperdrive test requires a disposable database");
  }
  const { workerOptions } = wrangler.unstable_getMiniflareWorkerOptions(config);
  // Wrangler gives an operator's local connection-string environment priority.
  // Always bind the database fixture, even when running from a developer shell.
  if (connectionString) workerOptions.hyperdrives = { [config.hyperdrive[0].binding]: connectionString };
  const out = await mkdtemp(join(tmpdir(), "worker-upload-"));
  let mf;
  try {
    execFileSync(process.execPath, [cli,
      "deploy", "--dry-run", "--config", path, "--outdir", out], {
      cwd: out, stdio: "inherit", env: { ...process.env, WRANGLER_SEND_METRICS: "false",
        CLOUDFLARE_CF_FETCH_ENABLED: "false", CI: "1" },
    });
    const entry = config.no_bundle
      ? basename(config.main)
      : basename(config.main, extname(config.main)) + ".js";
    const allowed = new Set([entry, entry + ".map", "README.md"]);
    const unexpected = (await readdir(out)).filter(name => !allowed.has(name));
    if (unexpected.length) throw new Error("Unexpected Worker upload modules: " + unexpected.join(", "));
    mf = new Miniflare({ ...workerOptions, modules: true, scriptPath: join(out, entry), cf: false,
      modulesRoot: out, handleRuntimeStdio });
    await mf.ready;
    return await test(mf);
  } finally {
    try { await mf?.dispose(); } finally { await rm(out, { recursive: true, force: true }); }
  }
}
