import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const cli = path.resolve(
  process.argv[2] ?? "_build/js/release/build/cmd/main/main.js",
);
assert.ok(fs.existsSync(cli), `CLI bundle not found at ${cli}`);

// Load the same literal fixtures exercised by both SDK backends.
const corpus = "_build/js/release/build/dev/git_cases/git_cases.js";
assert.ok(fs.existsSync(corpus), "Build the JS release first (missing " + corpus + ")");
const fixtures = JSON.parse(run(process.execPath, [corpus]).stdout);
assert.equal(fixtures.length, 26);
const cases = fixtures.filter(f => !f.posix || process.platform !== "win32");

function run(command, args, acceptableStatus = [0]) {
  const result = spawnSync(command, args, { encoding: "utf8" });
  if (result.error) throw result.error;
  assert.ok(
    acceptableStatus.includes(result.status),
    `${command} ${args.join(" ")} exited with ${result.status}\n${result.stderr}`,
  );
  return result;
}

function write(root, relative, content) {
  const target = path.join(root, relative);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, content, "utf8");
}

// Do not let the developer's repository or global excludes affect our fixtures.
for (const key of Object.keys(process.env)) {
  if (key.startsWith("GIT_")) delete process.env[key];
}
process.env.GIT_CONFIG_NOSYSTEM = "1";
const version = run("git", ["--version"]).stdout.trim();
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sievepath-gitignore-"));
try {
  const emptyExcludes = path.join(tmp, "empty-excludes");
  fs.writeFileSync(emptyExcludes, "");
  process.env.GIT_CONFIG_GLOBAL = emptyExcludes;

  // The directory's filename lookup and Git's core.ignoreCase are independent.
  // Skip this extra fixture on case-folding POSIX volumes (outside the matrix).
  write(tmp, "case-probe", "");
  const aliases = fs.existsSync(path.join(tmp, "CASE-PROBE"));
  const windows = process.platform === "win32";
  if (windows || !aliases) {
    for (const fold of [false, true]) {
      const files = ["build.log", "manual.LOG", "pkg/keep.log", "pkg/drop.log", "src/main.mbt"];
      cases.push({
        name: "mixed-case Git names, core.ignoreCase=" + fold,
        mixedNames: true, fold, files,
        rules: { ".GITIGNORE": "*.log\n", "pkg/.GitIgnore": "!keep.log\n" },
        kept: windows && aliases ? ["pkg/keep.log", "src/main.mbt", ...(fold ? [] : ["manual.LOG"])] : files,
      });
    }
  }

  for (const [i, fixture] of cases.entries()) {
    const root = path.join(tmp, String(i));
    fs.mkdirSync(root);
    if (fixture.mixedNames) fs.mkdirSync(path.join(root, ".GIT"));
    run("git", ["-C", root, "init", "--quiet", "--template="]);
    if (fixture.mixedNames) {
      // Git uses .GIT on ordinary Windows volumes. On Linux it is a separate directory.
      write(root, ".GIT/fixture-marker", "");
      write(root, "pkg/.GiT", "gitdir: example\n");
      assert.ok(fs.existsSync(path.join(root, ".git/config")));
    }
    for (const [file, content] of Object.entries(fixture.rules)) {
      write(root, file, content);
    }
    for (const file of fixture.files) write(root, file, "fixture\n");

    const flags = fixture.fold ? ["--case-insensitive"] : [];
    const result = JSON.parse(
      run(process.execPath, [cli, "filter", root, "--json", ...flags]).stdout,
    );
    const included = new Set(result.included.map((entry) => entry.path));
    const ignored = new Set(result.ignored.map((entry) => entry.path));

    if (fixture.mixedNames) {
      for (const name of [".GIT", ".GIT/fixture-marker", "pkg/.GiT"]) {
        assert.equal(included.has(name), !windows, name);
        assert.ok(!ignored.has(name), name);
      }
      for (const entry of [...included, ...ignored]) {
        assert.ok(!/^\.git(?:\/|$)/.test(entry));
        if (windows) assert.ok(!/^\.git(?:\/|$)/i.test(entry));
      }
      const policy = path.join(tmp, "policy.json");
      fs.writeFileSync(policy, JSON.stringify({ required: ["/pkg/keep.log"], forbidden: ["/build.log", "/.GIT/fixture-marker"] }));
      const verify = run(process.execPath, [cli, "verify", root, "--policy", policy, "--json", ...flags],
        [windows && aliases ? 0 : 2]);
      assert.equal(JSON.parse(verify.stdout).passed, windows && aliases);
    }

    for (const file of fixture.files) {
      const git = run(
        "git",
        [
          "-C", root,
          "-c", `core.excludesFile=${emptyExcludes}`,
          "-c", "core.ignoreCase=" + Boolean(fixture.fold),
          "check-ignore", "--no-index", "--quiet", "--", file,
        ],
        [0, 1],
      );
      const gitKeeps = git.status === 1;
      const description = `${fixture.name}: ${file}`;
      assert.equal(gitKeeps, fixture.kept.includes(file), `Unexpected Git result for ${description}`);
      assert.equal(included.has(file), gitKeeps, `Filter differs from Git for ${description}`);
      assert.equal(ignored.has(file), !gitKeeps, `Missing ignored entry for ${description}`);
      const explanation = JSON.parse(
        run(process.execPath, [cli, "explain", root, file, "--json", ...flags]).stdout,
      );
      assert.equal(
        explanation.decision.verdict,
        gitKeeps ? "included" : "ignored",
        `Explanation differs from Git for ${description}`,
      );
      assert.equal(explanation.decision.path, file, "Explanation changed the file name");
      assert.equal(explanation.decision.is_dir, false, "Explanation changed the entry type");
    }
  }

  // Replay the actual rule edit shown in the demo. Git enumerates the files
  // independently, without calling SievePath's traversal or its matcher.
  const dir = path.join(tmp, "release");
  const files = ["dist/app.js", "dist/app.js.map", "dist/debug.js", "config/prod.key",
    ".env", "debug.log", "cache/build.tmp", "LICENSE", "README.md", "assets/icon.svg",
    "assets/main.css", "src/index.mbt"];
  for (const name of files) write(dir, name, "");
  run("git", ["-C", dir, "init", "--quiet", "--template="]);
  const page = path.join(tmp, "walkthrough.html");
  const demo = run(process.execPath, [cli, "demo", "--html", page]).stdout;
  const report = fs.readFileSync(page, "utf8");
  const edit = report.match(/<pre>(.*?)<\/pre>/s)[1];
  const lines = [...edit.matchAll(/<(del|ins|span)>..([^<]*)<\/\1>/gu)];
  assert.equal(lines.length, 8);
  const snapshots = ["ins", "del"].map(skip => {
    const rules = lines.filter(m => m[1] !== skip).map(m => m[2]);
    write(dir, ".gitignore", rules.join("\n") + "\n");
    const listed = run("git", ["-C",dir,"-c","core.excludesFile="+emptyExcludes,
      "ls-files","--others","--exclude-standard","-z"]).stdout.split("\0");
    return new Set(listed.filter(name => name && name !== ".gitignore"));
  });
  const [before, after] = snapshots;
  const expected = files.filter(name => before.has(name) !== after.has(name))
    .map(name => [name,before.has(name) ? "纳入" : "忽略",after.has(name) ? "纳入" : "忽略"]);
  const rows = [...report.matchAll(/<tr><td><code>([^<]*)<\/code><\/td><td>([^<]*)<\/td><td>([^<]*)<\/td><\/tr>/g)];
  assert.deepEqual(rows.map(m => m.slice(1)).sort(), expected.sort());
  for (const [i, set] of snapshots.entries()) {
    const missing = ["LICENSE","dist/app.js"].filter(f => !set.has(f)).length;
    const banned = [".env","config/prod.key"].filter(f => set.has(f)).length;
    const status = missing || banned ? "FAIL" : "PASS";
    const summary = status + " included=" + set.size + " ignored=" + (files.length-set.size);
    assert.ok(demo.includes((i ? "After\n" : "Before\n") + summary + " missing=" + missing + " forbidden=" + banned));
  }
  console.log("Demo replay passed against git ls-files for two 12-file snapshots.");

  const total = cases.reduce((count, fixture) => count + fixture.files.length, 0);
  console.log(`Git ignore parity passed for ${cases.length} scenarios and ${total} paths (${version}).`);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
