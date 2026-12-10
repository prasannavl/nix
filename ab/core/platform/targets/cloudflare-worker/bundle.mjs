import { execFileSync } from "node:child_process";
import { mkdir, mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, extname, join, resolve } from "node:path";

const [entry, output, compatibilityDate, ...flags] = process.argv.slice(2);
const cli = resolve("node_modules/wrangler/bin/wrangler.js");
const scratch = await mkdtemp(join(tmpdir(), "bundle-worker-"));
try {
  const config = join(scratch, "wrangler.json");
  const upload = join(scratch, "upload");
  await writeFile(config, JSON.stringify({
    name: "worker", main: resolve(entry),
    compatibility_date: compatibilityDate, compatibility_flags: flags,
  }));
  // Use the product lock and Wrangler's workerd export conditions for dependencies.
  execFileSync(process.execPath, [cli, "deploy", "--config", config, "--dry-run",
    "--minify", "--outdir", upload], {
    cwd: scratch, stdio: "inherit",
    env: { ...process.env, WRANGLER_SEND_METRICS: "false", CLOUDFLARE_CF_FETCH_ENABLED: "false" },
  });
  const module = basename(entry, extname(entry)) + ".js";
  const extra = (await readdir(upload)).filter(name =>
    ![module, module + ".map", "README.md"].includes(name));
  if (extra.length) throw new Error("Expected a single Worker module, found " + extra.join(", "));
  await mkdir(dirname(output), { recursive: true });
  const source = await readFile(join(upload, module), "utf8");
  await writeFile(output, source.replace(/\n\/\/# sourceMappingURL=[^\r\n]+\s*$/, "\n"));
} finally {
  await rm(scratch, { recursive: true, force: true });
}
