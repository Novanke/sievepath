import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const readme = fs.readFileSync("README.md", "utf8").replaceAll("\r\n", "\n");
const manifest = fs.readFileSync("moon.mod", "utf8");
const version = manifest.match(/^version = "([^"]+)"/m)[1];
assert.ok(readme.includes("moon add Novanke/sievepath@" + version + "\n"));
assert.ok(readme.includes("git clone --branch v" + version + " "));
assert.ok(readme.includes("Apache-2.0") && manifest.includes('license = "Apache-2.0"'));
// SHA-256 of https://www.apache.org/licenses/LICENSE-2.0.txt
assert.equal(createHash("sha256").update(fs.readFileSync("LICENSE")).digest("hex"),
  "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30");

// Test the documented package against this commit before its registry release.
const snippets = [...readme.matchAll(/```moonbit\n([\s\S]*?)\n```/g)].map(m => m[1]);
assert.equal(snippets.length, 2);
const parent = fs.realpathSync(os.tmpdir());
const temp = fs.mkdtempSync(path.join(parent, "sievepath-readme-"));
try {
  for (const file of fs.readdirSync(".")) {
    if (file === "moon.mod" || file === "moon.pkg" || (file.endsWith(".mbt") && !file.endsWith("test.mbt"))) {
      fs.copyFileSync(file, path.join(temp, file));
    }
  }
  fs.mkdirSync(path.join(temp, "app"));
  fs.writeFileSync(path.join(temp, "app/moon.pkg"), snippets[0]);
  fs.writeFileSync(path.join(temp, "app/main.mbt"), snippets[1]);
  for (const target of ["wasm-gc", "js"]) {
    const args = ["run", "app", "--target", target, "--release", "--deny-warn"];
    assert.ok(readme.includes("moon " + args.join(" ")));
    const output = execFileSync("moon", args, { cwd: temp, encoding: "utf8" });
    for (const expected of ["glob hit: true", "Verdict: ignored", "[error][unreachable_negation]", "FAIL included=2 ignored=1 missing=1 forbidden=1", "blocked_by_ignored_parent"]) {
      assert.ok(readme.includes(expected) && output.includes(expected), output);
    }
  }
} finally {
  assert.equal(fs.realpathSync(temp), temp);
  assert.equal(path.dirname(temp), parent);
  fs.rmSync(temp, { recursive: true, force: true });
}

const cli = "_build/js/release/build/cmd/main/main.js";
const commands = readme.split("\n").filter(line => line.startsWith("node " + cli + " diff "));
assert.equal(commands.length, 3);
assert.equal(commands.filter(line => line.includes(" --scope filter_sdk ")).length, 1);
for (const command of commands) {
  const args = command.split(" ").slice(1).map(arg => arg.replace(/^"|"$/g, ""));
  if (args.includes("--deny-ignore")) {
    const run = spawnSync(process.execPath, args, { encoding: "utf8" });
    assert.equal(run.status, 2, run.stderr);
    assert.equal(JSON.parse(run.stdout).risk_count, 4);
    continue;
  }
  const result = JSON.parse(execFileSync(process.execPath, args, { encoding: "utf8" }));
  const dirs = args.includes("--scope") ? ["filter_sdk"] : ["audit_sdk", "filter_sdk", "impact_sdk"];
  assert.deepEqual(result.newly_ignored.map(item => item.path), dirs.map(dir => dir + "/moon.pkg"));
  assert.deepEqual(result.newly_included.map(item => item.path), dirs.map(dir => dir + "/main.mbt"));
}
console.log("README SDK, CLI diff examples and Apache-2.0 text verified.");
