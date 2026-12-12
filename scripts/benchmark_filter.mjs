import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(import.meta.url);

if (process.argv[2] === "--measure") {
  const [, , , bundle, directory, metricFile, target] = process.argv;
  const command = target ? ["explain", directory, target] : ["filter", directory];
  process.argv = [process.execPath, bundle, ...command, "--json"];
  process.once("exit", () => {
    fs.writeFileSync(metricFile, JSON.stringify(process.resourceUsage()));
  });
  createRequire(import.meta.url)(bundle);
} else {
  const [, , before, after, ...flags] = process.argv;
  const modes = ["--explain", "--explain-many-rules", "--explain-large-rule-text", "--explain-stream-rules"];
  assert.ok(before && after && (flags.length === 0 || (flags.length === 1 && modes.includes(flags[0]))),
    "usage: node scripts/benchmark_filter.mjs <before.js> <after.js> [--explain|--explain-many-rules|--explain-large-rule-text|--explain-stream-rules]");
  const parent = fs.realpathSync(os.tmpdir());
  const buildDir = fs.mkdtempSync(path.join(parent, "sievepath-bench-build-"));
  try {
    const build = spawnSync("moon", [
      "build", "dev/benchmark_filter", "--target", "js", "--release", "--deny-warn",
      "--target-dir", buildDir,
    ], { cwd: new URL("../", import.meta.url), encoding: "utf8" });
    if (build.error) throw build.error;
    assert.equal(build.status, 0, build.stderr + build.stdout);
    const driver = path.join(buildDir, "js/release/build/dev/benchmark_filter/benchmark_filter.js");
    const run = spawnSync(process.execPath, [driver, script, path.resolve(before), path.resolve(after), ...flags], {
      stdio: "inherit",
    });
    if (run.error) throw run.error;
    process.exitCode = run.status ?? 1;
  } finally {
    assert.equal(fs.realpathSync(buildDir), buildDir);
    assert.equal(path.dirname(buildDir), parent);
    fs.rmSync(buildDir, { recursive: true, force: true });
  }
}
