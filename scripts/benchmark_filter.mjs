import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const thisScript = fileURLToPath(import.meta.url);

if (process.argv[2] === "--measure") {
  const [, , , bundle, directory, metricFile] = process.argv;
  process.argv = [process.execPath, bundle, "filter", directory, "--json"];
  process.once("exit", () => {
    fs.writeFileSync(metricFile, JSON.stringify(process.resourceUsage()));
  });
  createRequire(import.meta.url)(bundle);
} else {
  const [, , before, after] = process.argv;
  assert.ok(before && after, "usage: node scripts/benchmark_filter.mjs <before.js> <after.js>");
  compare(path.resolve(before), path.resolve(after));
}

function write(root, name, content) {
  const file = path.join(root, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content, "utf8");
}

function createFixture(root, leafDirectories, filesPerLeaf) {
  const suffixes = ["txt", "log", "tmp", "trace"];
  write(root, ".gitignore", [
    "pruned/", "!pruned/", "pruned/", "*.log", "*.tmp", "!important.tmp",
    "*.cache", "*.bak", "*.obj", "*.class", "*.pyc", "*.pyo", "*.swp",
    "*.map", "*.bak2", "*.orig", "*.min.js", "*.stamp", "*.dump", "*.prof",
  ].join("\n") + "\n");
  for (let group = 0; group < 8; group++) {
    write(root, `workspace/group-${group}/.gitignore`, "*.trace\n!keep.trace\n");
  }
  const examplePaths = [];
  for (let leaf = 0; leaf < leafDirectories; leaf++) {
    const section = leaf % 4 === 0 ? "pruned" : "active";
    const directory = `workspace/group-${leaf % 8}/${section}/unit-${leaf}/data`;
    fs.mkdirSync(path.join(root, directory), { recursive: true });
    for (let i = 0; i < filesPerLeaf; i++) {
      const filename = i === 2 ? "important.tmp" : `file-${i}.${suffixes[i % suffixes.length]}`;
      fs.writeFileSync(path.join(root, directory, filename), "example\n");
      if ((leaf === 0 && i === 0) || (leaf === 1 && i < 3)) {
        examplePaths.push(`${directory}/${filename}`);
      }
    }
  }
  return examplePaths;
}

function fileHash(filename) {
  const handle = fs.openSync(filename, "r");
  const hash = createHash("sha256");
  const buffer = Buffer.alloc(64 * 1024);
  try {
    for (let size = fs.readSync(handle, buffer); size > 0; size = fs.readSync(handle, buffer)) {
      hash.update(buffer.subarray(0, size));
    }
  } finally {
    fs.closeSync(handle);
  }
  return hash.digest("hex");
}

function measure(bundle, directory, output, metrics) {
  const handle = fs.openSync(output, "w");
  const start = performance.now();
  let result;
  try {
    result = spawnSync(process.execPath, [thisScript, "--measure", bundle, directory, metrics], {
      stdio: ["ignore", handle, "inherit"],
    });
  } finally {
    fs.closeSync(handle);
  }
  const wallMs = performance.now() - start;
  if (result.error) throw result.error;
  assert.equal(result.status, 0, `filter failed for ${bundle}`);
  const { maxRSS } = JSON.parse(fs.readFileSync(metrics, "utf8"));
  assert.ok(maxRSS > 0, "Node did not report peak RSS");
  return { wallMs, peakKiB: maxRSS, sha256: fileHash(output) };
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)];
}

function explain(bundle, directory, target) {
  const result = spawnSync(process.execPath, [bundle, "explain", directory, target, "--json"]);
  if (result.error) throw result.error;
  assert.equal(result.status, 0, result.stderr.toString());
  return result.stdout;
}

function runFixture(temp, name, leafDirectories, filesPerLeaf, bundles) {
  const directory = path.join(temp, name);
  const targets = createFixture(directory, leafDirectories, filesPerLeaf);
  const output = path.join(temp, "report.json");
  const metrics = path.join(temp, "metrics.json");
  const [beforeWarm, afterWarm] = bundles.map((bundle) =>
    measure(bundle, directory, output, metrics)
  );
  assert.equal(beforeWarm.sha256, afterWarm.sha256, "Warmup filter JSON differs");
  for (const target of targets) {
    assert.deepEqual(explain(bundles[0], directory, target), explain(bundles[1], directory, target));
  }
  const samples = [[], []];
  for (let trial = 0; trial < 5; trial++) {
    for (const index of trial % 2 === 0 ? [0, 1] : [1, 0]) {
      const sample = measure(bundles[index], directory, output, metrics);
      assert.equal(sample.sha256, beforeWarm.sha256, "Timed filter JSON differs");
      samples[index].push(sample);
    }
  }
  const [before, after] = samples.map((runs) => ({
    medianWallMs: median(runs.map((sample) => sample.wallMs)),
    medianPeakKiB: median(runs.map((sample) => sample.peakKiB)),
    maxPeakKiB: Math.max(...runs.map((sample) => sample.peakKiB)),
  }));
  return {
    fixture: name,
    dataFiles: leafDirectories * filesPerLeaf,
    leafDirectories,
    trialsPerBuild: 5,
    explainCases: targets.length,
    resultBytes: fs.statSync(output).size,
    resultSha256: beforeWarm.sha256,
    before,
    after,
  };
}

function compare(before, after) {
  assert.ok(fs.statSync(before).isFile() && fs.statSync(after).isFile(), "Both CLI bundles are required");
  const tempRoot = fs.realpathSync(os.tmpdir());
  const temp = fs.mkdtempSync(path.join(tempRoot, "sievepath-bench-"));
  try {
    console.log(JSON.stringify({
      node: process.version,
      platform: process.platform,
      cpu: os.cpus()[0]?.model,
    }));
    const bundles = [before, after];
    console.log(JSON.stringify(runFixture(temp, "shared-parents", 128, 256, bundles)));
    console.log(JSON.stringify(runFixture(temp, "sparse-parents", 6000, 1, bundles)));
  } finally {
    assert.equal(path.dirname(fs.realpathSync(temp)), tempRoot);
    fs.rmSync(temp, { recursive: true, force: true });
  }
}
