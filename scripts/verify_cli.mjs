import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const cliEntry = path.resolve(
  process.argv[2] ?? "_build/js/release/build/cmd/main/main.js",
);
assert.ok(fs.existsSync(cliEntry), `CLI bundle not found at ${cliEntry}`);

function runCli(args, env = process.env, nodeArgs = []) {
  return spawnSync(process.execPath, [...nodeArgs, cliEntry, ...args], {
    encoding: "utf8",
    env,
  });
}

const tempParent = fs.realpathSync(os.tmpdir());
const tmpRoot = fs.mkdtempSync(path.join(tempParent, "sievepath-cli-"));

function writeFile(rel, content) {
  const full = path.join(tmpRoot, rel);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, content, "utf8");
  return full;
}

try {
  // 构造包含多层级联 .gitignore 的真实工作目录夹具
  writeFile(
    "repo/.gitignore",
    "*.log\ndist/\n!dist/keep.wasm\n*.gen.ts\n",
  );
  writeFile("repo/packages/web/.gitignore", "!*.gen.ts\n.env.local\n");
  writeFile("repo/src/main.mbt", "fn main {}\n");
  writeFile("repo/debug.log", "trace\n");
  writeFile("repo/dist/app.js", "console.log(1)\n");
  writeFile("repo/dist/keep.wasm", "wasm\n");
  writeFile("repo/packages/api/schema.gen.ts", "export {}\n");
  writeFile("repo/packages/web/routes.gen.ts", "export {}\n");
  writeFile("repo/packages/web/.env.local", "SECRET=1\n");

  const repoDir = path.join(tmpRoot, "repo");

  // 1. filter 子命令（JSON 输出 + 级联覆盖 + 父目录剪枝）
  const filterRes = runCli(["filter", repoDir, "--json"]);
  assert.equal(filterRes.status, 0, filterRes.stderr);
  const filterJson = JSON.parse(filterRes.stdout);
  const includedPaths = filterJson.included.map((x) => x.path);
  const ignoredPaths = filterJson.ignored.map((x) => x.path);
  assert.ok(includedPaths.includes("src/main.mbt"));
  assert.ok(includedPaths.includes("packages/web/routes.gen.ts"));
  assert.ok(ignoredPaths.includes("packages/api/schema.gen.ts"));
  assert.ok(ignoredPaths.includes("packages/web/.env.local"));
  assert.ok(ignoredPaths.includes("dist/keep.wasm"));

  // 2. explain 子命令（验证父目录剪枝阻断和被锁死的否定规则）
  const explainRes = runCli([
    "explain",
    repoDir,
    "dist/keep.wasm",
    "--json",
  ]);
  assert.equal(explainRes.status, 0, explainRes.stderr);
  const explainJson = JSON.parse(explainRes.stdout);
  assert.equal(explainJson.decision.verdict, "ignored");
  assert.equal(explainJson.decision.reason.kind, "blocked_by_ignored_parent");
  assert.equal(explainJson.blocked_negations.length, 1);

  // 3. explain --flat（.dockerignore 扁平反选语义）
  const flatExplain = runCli([
    "explain",
    repoDir,
    "dist/keep.wasm",
    "--flat",
    "--json",
  ]);
  assert.equal(flatExplain.status, 0, flatExplain.stderr);
  const flatJson = JSON.parse(flatExplain.stdout);
  assert.equal(flatJson.decision.verdict, "included");

  // Custom rule files in sibling scopes still advance global rule IDs.
  const scoped = path.join(tmpRoot, "scoped");
  writeFile("scoped/.gitignore", "z/\n");
  writeFile("scoped/rules.skip", "*.log\n");
  writeFile("scoped/a/rules.skip", "# comment\n\n[\n*.tmp\n");
  writeFile("scoped/a/deep/rules.skip", "kept.log\n");
  writeFile("scoped/z/rules.skip", "deep/kept.log\n");
  writeFile("scoped/z/deep/rules.skip", "\n!kept.log\n");
  writeFile("scoped/z/deep/kept.log", "fixture\n");
  const explainScoped = runCli([
    "explain", scoped, "z/deep/kept.log", "--ignore-name", "rules.skip", "--json",
  ]);
  assert.equal(explainScoped.status, 0, explainScoped.stderr);
  const scopedDecision = JSON.parse(explainScoped.stdout).decision;
  assert.equal(scopedDecision.verdict, "included");
  assert.equal(scopedDecision.reason.rule_id, 5);
  assert.deepEqual(scopedDecision.trace.map(step => [
    step.rule_id, step.source.file, step.source.scope_dir, step.source.line,
    step.source.raw_line, step.matched_target, step.superseded,
  ]), [
    [1, "rules.skip", "", 1, "*.log", "z/deep/kept.log", true],
    [3, "z/rules.skip", "z", 1, "deep/kept.log", "z/deep/kept.log", true],
    [5, "z/deep/rules.skip", "z/deep", 2, "!kept.log", "z/deep/kept.log", false],
  ]);

  const override = runCli([
    "explain", path.join(tmpRoot, "missing"), "kept.log",
    "--rules", path.join(scoped, "rules.skip"), "--json",
  ]);
  assert.equal(override.status, 0, override.stderr);
  const overrideDecision = JSON.parse(override.stdout).decision;
  assert.equal(overrideDecision.verdict, "ignored");
  assert.equal(overrideDecision.reason.rule_id, 1);

  // Probe real files without depending on platform-specific permissions.
  const ruleRoot = path.join(tmpRoot, "read-order");
  const rootRule = writeFile("read-order/.gitignore", "*.log\n");
  const deepRule = writeFile("read-order/a/deep/.gitignore", "*.tmp\n");
  const selectedRule = writeFile("read-order/z/.gitignore", "!keep.log\n# followup\n");
  const lateRule = writeFile("read-order/zz/.gitignore", "*.bak\n");
  const readOrder = [rootRule, deepRule, selectedRule, lateRule];
  const splitTarget = "\uFEFF🦊.log";
  const splitRule = writeFile(
    "byte-boundary/.gitignore",
    "\uFEFF*.log\r\n# note\r\n[\r\n" + splitTarget + "\r\n!" + splitTarget,
  );
  const scratch = path.join(tmpRoot, "scratch");
  fs.mkdirSync(scratch);
  const scratchEnv = { ...process.env, TMPDIR: scratch, TMP: scratch, TEMP: scratch };
  const readLog = path.join(tmpRoot, "reads.json");
  const probe = writeFile("probe.cjs", `
    const fs = require("node:fs");
    const { openSync, readSync, closeSync, readdirSync } = fs;
    const { files, faults, scanAt, log, readSize, closeFault } = JSON.parse(process.env.SIEVEPATH_CLI_IO_PROBE);
    const opened = [], closed = [], handles = new Map();
    fs.openSync = (file, ...args) => {
      const fd = openSync(file, ...args);
      if (files.includes(file) && args[0] === "r") {
        opened.push(file);
        handles.set(fd, { file, reads: 0 });
      }
      return fd;
    };
    fs.readSync = (fd, ...args) => {
      const handle = handles.get(fd);
      if (handle) {
        if (handle.reads++ === faults[handle.file]) throw new Error("rule read fault");
        if (readSize) args[2] = Math.min(args[2], readSize);
      }
      return readSync(fd, ...args);
    };
    fs.closeSync = fd => {
      closeSync(fd);
      const handle = handles.get(fd);
      if (handle) {
        closed.push(handle.file);
        handles.delete(fd);
        if (handle.file === closeFault) throw new Error("rule close fault");
      }
    };
    fs.readdirSync = (dir, ...args) => {
      if (dir === scanAt) throw new Error("directory scan fault");
      return readdirSync(dir, ...args);
    };
    process.on("exit", () => fs.writeFileSync(log, JSON.stringify({ opened, closed })));
  `);
  function probeRuleReads(target, expectedReads, {
    dir = ruleRoot, files = readOrder, faults = {}, scanAt, readSize, closeFault, args,
  } = {}) {
    const env = {
      ...scratchEnv,
      SIEVEPATH_CLI_IO_PROBE: JSON.stringify({ files, faults, scanAt, log: readLog, readSize, closeFault }),
    };
    const result = runCli(args ?? ["explain", dir, target, "--json"], env, ["--require", probe]);
    assert.deepEqual(JSON.parse(fs.readFileSync(readLog, "utf8")), {
      opened: expectedReads, closed: expectedReads,
    });
    return result;
  }
  const scanFault = probeRuleReads("../bad", [], {
    faults: { [deepRule]: 0 },
    scanAt: path.dirname(lateRule),
  });
  assert.equal(scanFault.status, 1);
  assert.equal(scanFault.stderr, "directory scan fault\n");
  assert.equal(scanFault.stdout, "");

  const readFault = probeRuleReads("../bad", [rootRule, deepRule], {
    faults: { [deepRule]: 0, [selectedRule]: 0 },
  });
  assert.equal(readFault.status, 1);
  assert.equal(readFault.stderr, "failed to read " + deepRule + ": rule read fault\n");
  assert.equal(readFault.stdout, "");

  const midstreamFault = probeRuleReads("z/keep.log", readOrder.slice(0, 3), {
    faults: { [selectedRule]: 1 }, readSize: 10, closeFault: selectedRule,
  });
  assert.equal(midstreamFault.status, 1);
  assert.equal(midstreamFault.stderr, "failed to read " + selectedRule + ": rule read fault\n");
  assert.equal(midstreamFault.stdout, "");

  const orderedExplain = probeRuleReads("z/keep.log", readOrder);
  assert.equal(orderedExplain.status, 0, orderedExplain.stderr);
  const orderedDecision = JSON.parse(orderedExplain.stdout).decision;
  assert.equal(orderedDecision.verdict, "included");
  assert.deepEqual(orderedDecision.trace.map(step => step.rule_id), [1, 2]);

  const splitExplain = probeRuleReads(splitTarget, [splitRule], {
    dir: path.dirname(splitRule), files: [splitRule], readSize: 1,
  });
  assert.equal(splitExplain.status, 0, splitExplain.stderr);
  const splitDecision = JSON.parse(splitExplain.stdout).decision;
  assert.equal(splitDecision.verdict, "included");
  assert.deepEqual(splitDecision.trace.map(step => [
    step.rule_id, step.source.line, step.source.raw_line, step.superseded,
  ]), [
    [1, 1, "*.log\r", true],
    [2, 4, splitTarget + "\r", true],
    [3, 5, "!" + splitTarget, false],
  ]);

  // 4. audit 子命令（捕获 repo/.gitignore 中的不可达反选，返回退出码 2）
  const auditBad = runCli(["audit", repoDir, "--json"]);
  assert.equal(auditBad.status, 2);
  const auditBadJson = JSON.parse(auditBad.stdout);
  assert.equal(auditBadJson.error_count, 1);
  assert.equal(auditBadJson.findings[0].kind, "unreachable_negation");

  // 5. audit 干净规则文件返回退出码 0
  const cleanFile = writeFile("rules/clean.gitignore", "dist/*\n!dist/keep.wasm\n*.log\n");
  const auditGood = runCli(["audit", cleanFile, "--strict", "--json"]);
  assert.equal(auditGood.status, 0, auditGood.stderr);
  const auditGoodJson = JSON.parse(auditGood.stdout);
  assert.equal(auditGoodJson.findings.length, 0);

  const wildcardRoot = path.join(tmpRoot, "wildcard");
  const wildcardFile = writeFile("wildcard/.gitignore", "logs/*/\n!logs/*/keep.log\n");
  writeFile("wildcard/logs/api/keep.log", "keep");
  const blocked = runCli(["audit", wildcardRoot, "--json"]);
  assert.equal(blocked.status, 2, blocked.stderr);
  const [issue] = JSON.parse(blocked.stdout).findings;
  assert.equal(issue.kind, "unreachable_negation");
  assert.equal(issue.source.line, 2);
  assert.equal(issue.related_source.line, 1);
  assert.equal(runCli(["audit", wildcardRoot, "--flat", "--strict"]).status, 0);
  fs.appendFileSync(wildcardFile, "!logs/api/\n");
  const opened = runCli(["audit", wildcardRoot, "--strict", "--json"]);
  assert.equal(opened.status, 0, opened.stderr);
  assert.deepEqual(JSON.parse(opened.stdout).findings, []);

  const classes = writeFile("rules/classes.ignore", "[a\\-z].b\n[a-z].b\n");
  const distinct = runCli(["audit", classes, "--strict", "--json"]);
  assert.equal(distinct.status, 0, distinct.stderr);
  assert.deepEqual(JSON.parse(distinct.stdout).findings, []);
  fs.appendFileSync(classes, "[a\\-z].b\n");
  const repeated = runCli(["audit", classes, "--strict", "--json"]);
  assert.equal(repeated.status, 2, repeated.stderr);
  const issues = JSON.parse(repeated.stdout).findings;
  assert.equal(issues.length, 1);
  assert.equal(issues[0].source.line, 3);
  assert.equal(issues[0].related_source.line, 1);

  // Independent targets must exactly match individual runs including source paths.
  const roots = ["one", "two space"].map(name =>
    path.dirname(writeFile(name + "/.gitignore", "*.log\n")));
  assert.equal(runCli(["audit", ...roots, "--strict"]).status, 2);
  const separate = runCli(["audit", "--independent", ...roots, "--strict", "--json"]);
  assert.equal(separate.status, 0, separate.stderr);
  assert.equal(JSON.parse(separate.stdout).warning_count, 0);
  writeFile("one/src/.gitignore", "logs/*/\n!logs/*/keep\n");
  const targets = [...roots, classes];
  const combined = runCli(["audit", ...targets, "--independent", "--json"]);
  assert.equal(combined.status, 2, combined.stderr);
  const summary = JSON.parse(combined.stdout);
  assert.equal(summary.error_count, 1);
  assert.equal(summary.warning_count, 1);
  assert.equal(summary.project_count, 3);
  assert.deepEqual(summary.projects, targets.map(target => ({
    target, report: JSON.parse(runCli(["audit", target, "--json"]).stdout),
  })));
  const missing = runCli(["audit", "--independent", ...roots, path.join(tmpRoot, "missing"), "--json"]);
  assert.equal(missing.status, 1);
  assert.equal(missing.stdout, "");

  // Cross several output chunks with warnings only. Strict changes the status alone.
  writeFile("audit-many/.gitignore", 'logs/📁-"快照".log\n'.repeat(768));
  const warningDir = path.join(tmpRoot, "audit-many");
  for (const flags of [[], ["--json"]]) {
    const args = ["audit", warningDir, ...flags];
    const normal = runCli(args);
    const strict = runCli([...args, "--strict"]);
    assert.equal(normal.status, 0, normal.stderr);
    assert.equal(strict.status, 2, strict.stderr);
    assert.equal(strict.stdout, normal.stdout);
    assert.ok(Buffer.byteLength(normal.stdout) > 128 * 1024);
    assert.ok(normal.stdout.endsWith("\n") && !normal.stdout.endsWith("\n\n"));
    if (flags.length) {
      const report = JSON.parse(normal.stdout);
      assert.equal(report.warning_count, 767);
      assert.equal(report.findings.length, 767);
      assert.ok(report.findings.every((f, i) =>
        f.kind === "duplicate_rule" && f.source.line === i + 2 &&
        f.related_source.line === i + 1 && f.source.raw_line === 'logs/📁-"快照".log'));
    } else {
      assert.equal(normal.stdout.split("\n[warning][duplicate_rule]").length, 768);
      assert.ok(normal.stdout.includes(".gitignore:768 ("));
    }
  }

  // Missing values must not silently consume a mode or disable a CI gate.
  for (const args of [
    ["audit", warningDir, "--ignore-name", "--strict"],
    ["audit", warningDir, "--ignore-name", ""],
    ["filter", repoDir, "--ignore-name", "--json"],
    ["explain", repoDir, "debug.log", "--rules", "--flat"],
    ["diff", "--before", cleanFile, "--after", cleanFile, "--dir", repoDir, "--scope", "--json"],
  ]) {
    const invalid = runCli(args);
    assert.equal(invalid.status, 1);
    assert.equal(invalid.stdout, "");
    assert.match(invalid.stderr, /unknown or incomplete option/);
  }

  // 6. diff 子命令（量化修改规则前后对真实目录的影响）
  const beforeFile = writeFile("rules/before.gitignore", "dist/\n*.log\n");
  const afterFile = writeFile("rules/after.gitignore", "dist/**\n!dist/keep.wasm\n*.log\n*.gen.ts\n");
  const diffRes = runCli([
    "diff",
    "--before",
    beforeFile,
    "--after",
    afterFile,
    "--dir",
    repoDir,
    "--json",
  ]);
  assert.equal(diffRes.status, 0, diffRes.stderr);
  const diffJson = JSON.parse(diffRes.stdout);
  assert.deepEqual(
    diffJson.newly_included.map((x) => x.path),
    ["dist", "dist/keep.wasm"],
  );
  assert.deepEqual(
    diffJson.newly_ignored.map((x) => x.path),
    ["packages/api/schema.gen.ts", "packages/web/routes.gen.ts"],
  );

  // Scoped diff inherits the parent ignore and the child's exception.
  writeFile("scoped-diff/.gitignore", "app/**\n");
  writeFile("scoped-diff/app/dist/.gitignore", "!keep.wasm\n");
  for (const item of ["restore.txt", "dist/keep.wasm", "dist/drop.wasm"]) {
    writeFile("scoped-diff/app/" + item, "fixture\n");
  }
  const scopedRoot = path.join(tmpRoot, "scoped-diff");
  const scopedDiff = runCli([
    "diff", "--dir", scopedRoot, "--scope", "./app/",
    "--before", writeFile("rules/app-old", "!restore.txt\n"),
    "--after", writeFile("rules/app-new", "!dist/\n"), "--json",
  ], { ...process.env, TMPDIR: scopedRoot, TEMP: scopedRoot, TMP: scopedRoot });
  assert.equal(scopedDiff.status, 0, scopedDiff.stderr);
  const scopedImpact = JSON.parse(scopedDiff.stdout);
  assert.equal(scopedImpact.total_entries, 7);
  assert.deepEqual(scopedImpact.newly_ignored.map(x => x.path), ["app/restore.txt"]);
  assert.deepEqual(scopedImpact.newly_included.map(x => x.path), ["app/dist", "app/dist/keep.wasm"]);
  assert.equal(scopedImpact.newly_included[1].after.reason.source.file, "app/dist/.gitignore");
  assert.deepEqual(fs.readdirSync(scopedRoot).sort(), [".gitignore", "app"]);

  const guarded = runCli(["diff", "--dir", scopedRoot, "--scope", "./app/",
    "--before", path.join(tmpRoot, "rules/app-old"), "--after", path.join(tmpRoot, "rules/app-new"),
    "--deny-ignore", "app/*.txt", "--deny-include", "*.wasm", "--json"]);
  assert.equal(guarded.status, 2, guarded.stderr);
  const checked = JSON.parse(guarded.stdout);
  assert.deepEqual(checked.impact, scopedImpact);
  assert.equal(checked.risk_count, 2);
  assert.deepEqual(checked.risks.map(r => r.path), ["app/restore.txt", "app/dist/keep.wasm"]);

  const rootGuard = path.join(tmpRoot, "release");
  for (const file of [".env", "LICENSE", "src/lib/main.mbt", "README.md"]) writeFile("release/" + file, "");
  const releaseArgs = ["diff", "--dir", rootGuard, "--before", writeFile("rules/base", ".env\n"),
    "--after", writeFile("rules/changed", "LICENSE\nsrc/\n")];
  for (const args of [["filter", repoDir], ["audit", repoDir, "--strict"], ["explain", repoDir, "debug.log"]]) {
    const invalid = runCli([...args, "--ignore-name", "./.gitignore"]);
    assert.equal(invalid.status, 1);
    assert.equal(invalid.stdout, "");
    assert.match(invalid.stderr, /--ignore-name/);
  }
  const anchored = runCli([...releaseArgs, "--deny-ignore", "./LICENSE", "--json"]);
  assert.equal(anchored.status, 2, anchored.stderr);
  assert.equal(JSON.parse(anchored.stdout).risks[0].pattern, "./LICENSE");
  assert.equal(runCli([...releaseArgs, "--deny-ignore", "../LICENSE"]).status, 1);

  const blockedRelease = runCli([...releaseArgs, "--deny-include", ".env", "--deny-ignore", "/LICENSE",
    "--deny-ignore", "src/**/*.mbt"]);
  assert.equal(blockedRelease.status, 2, blockedRelease.stderr);
  assert.match(blockedRelease.stdout, /Protected changes: 3/);
  assert.match(blockedRelease.stdout, /newly_included "\.env"/);
  const cleanRelease = runCli([...releaseArgs, "--deny-ignore", "README.md", "--json"]);
  assert.equal(cleanRelease.status, 0, cleanRelease.stderr);
  assert.deepEqual(JSON.parse(cleanRelease.stdout).risks, []);
  for (const flags of [["--deny-ignore", "--json"], ["--deny-include", "["],
    ["--deny-ignore", "!LICENSE"]]) {
    const failed = runCli([...releaseArgs, ...flags]);
    assert.equal(failed.status, 1);
    assert.equal(failed.stdout, "");
  }

  const brokenAfter = runCli([...releaseArgs.slice(0, -1), writeFile("rules/broken", "[bad"), "--deny-include", ".env"]);
  assert.equal(brokenAfter.status, 1);
  assert.equal(brokenAfter.stdout, "");
  assert.match(brokenAfter.stderr, /diff: after .*broken:1:/);

  // CI must not accept a second snapshot or rule name that hides an earlier failure.
  const guardedArgs = [...releaseArgs, "--deny-include", "*.key", "--deny-ignore", "/LICENSE",
    "--deny-include", ".env", "--deny-ignore", "src/**/*.mbt", "--json"];
  const guardedResult = runCli(guardedArgs, scratchEnv);
  assert.equal(guardedResult.status, 2, guardedResult.stderr);
  assert.equal(JSON.parse(guardedResult.stdout).risk_count, 3);
  writeFile("release/.audit", "bad[\n");
  const strictAudit = ["audit", rootGuard, "--strict", "--ignore-name", ".audit", "--json"];
  assert.equal(runCli(strictAudit, scratchEnv).status, 2);
  for (const [args, option, replacement] of [
    [guardedArgs, "--after", releaseArgs[releaseArgs.indexOf("--before") + 1]],
    [guardedArgs, "--before", releaseArgs[releaseArgs.indexOf("--after") + 1]],
    [strictAudit, "--ignore-name", ".gitignore"],
  ]) {
    const result = runCli([...args, option, replacement], scratchEnv);
    assert.equal(result.status, 1);
    assert.equal(result.stdout, "");
    assert.equal(result.stderr.trim(), "duplicate argument: " + option);
    assert.deepEqual(fs.readdirSync(scratch), []);
  }

  // 7. 错误输入防护（不存在路径与越界路径返回非零退出码）
  const badPathRes = runCli(["explain", repoDir, "../escape.txt"]);
  assert.equal(badPathRes.status, 1);
  const missingFileRes = runCli(["audit", path.join(tmpRoot, "missing.ignore")]);
  assert.equal(missingFileRes.status, 1);

  if (process.platform === "win32") {
    const legacy = runCli(["explain", repoDir, "dist\\keep.wasm", "--json"]);
    assert.equal(legacy.status, 0, legacy.stderr);
    const decision = JSON.parse(legacy.stdout).decision;
    assert.equal(decision.path, "dist/keep.wasm");
    assert.equal(decision.verdict, "ignored");
  } else {
    writeFile("posix/name\\part.txt", "literal\n");
    writeFile("posix/name/part.txt", "nested\n");
    writeFile("posix/line\nbreak.txt", "newline in file name\n");
    const filter = runCli(["filter", path.join(tmpRoot, "posix"), "--json"]);
    assert.equal(filter.status, 0, filter.stderr);
    const paths = JSON.parse(filter.stdout).included.map(entry => entry.path);
    assert.deepEqual(paths, ["line\nbreak.txt", "name", "name/part.txt", "name\\part.txt"]);
    const oldRules = writeFile("rules/posix-before", "name/part.txt\n");
    const newRules = writeFile("rules/posix-after", "name\\\\part.txt\n");
    const changes = runCli([
      "diff", "--before", oldRules, "--after", newRules,
      "--dir", path.join(tmpRoot, "posix"), "--json",
    ]);
    assert.equal(changes.status, 0, changes.stderr);
    const report = JSON.parse(changes.stdout);
    assert.deepEqual(report.newly_ignored.map((entry) => entry.path), ["name\\part.txt"]);
    assert.deepEqual(report.newly_included.map((entry) => entry.path), ["name/part.txt"]);
  }

  writeFile("large/.gitignore", "dist/\n");
  const large = path.join(tmpRoot, "large");
  const largeEnv = { ...process.env, TMPDIR: large, TEMP: large, TMP: large };
  const lastFile = i => "dist/part-" + String(i).padStart(4, "0") + "-🦊" + "x".repeat(80) + ".zip";
  for (let i = 0; i < 768; i++) {
    writeFile("large/" + lastFile(i), "fixture\n");
  }
  const streamed = runCli(["filter", large, "--json"], largeEnv);
  assert.equal(streamed.status, 0, streamed.stderr);
  assert.ok(Buffer.byteLength(streamed.stdout) > 128 * 1024);
  assert.ok(streamed.stdout.endsWith("]}\n"));
  const streamedReport = JSON.parse(streamed.stdout);
  assert.equal(streamedReport.ignored_count, 769);
  assert.deepEqual(streamedReport.included.map(entry => entry.path), [".gitignore"]);
  assert.equal(streamedReport.ignored.at(-1).path, lastFile(767));
  assert.ok(streamedReport.ignored.slice(1).every((entry, index) => entry.path === lastFile(index)));
  assert.equal(streamedReport.ignored.at(-1).trace[0].matched_target, "dist");
  assert.equal(streamedReport.invalid_count, 0);
  assert.deepEqual(fs.readdirSync(large).sort(), [".gitignore", "dist"]);

  const textSpool = runCli(["filter", large, "--show-ignored"], largeEnv);
  assert.equal(textSpool.status, 0, textSpool.stderr);
  assert.equal(textSpool.stdout, "dist/\n" + Array.from({ length: 768 }, (_, i) => lastFile(i) + "\n").join(""));
  const badSpool = runCli(["filter", large, "--rules", path.join(tmpRoot, "missing"), "--json"], largeEnv);
  assert.equal(badSpool.status, 1);
  assert.equal(badSpool.stdout, "");
  assert.match(badSpool.stderr, /failed to read rule file/);
  assert.deepEqual(fs.readdirSync(large).sort(), [".gitignore", "dist"]);

  // Encoding failures are input failures even after successful reads or matches.
  const binaryRoot = path.join(tmpRoot, "binary");
  writeFile("binary/keep.log", "");
  const invalidFile = writeFile("binary/.gitignore", Buffer.from("*.log\0junk\n"));
  function assertReadFailure(result, file, cause) {
    assert.equal(result.status, 1, result.stderr);
    assert.equal(result.stdout, "");
    assert.ok(result.stderr.includes(file), result.stderr);
    assert.match(result.stderr, cause);
    assert.deepEqual(fs.readdirSync(scratch), []);
  }
  for (const args of [
    ["filter", binaryRoot, "--json"],
    ["explain", binaryRoot, "keep.log"],
    ["audit", "--independent", rootRule, binaryRoot, "--strict", "--json"],
    ["diff", "--dir", binaryRoot, "--before", rootRule, "--after", invalidFile, "--deny-ignore", "*.log", "--json"],
  ]) assertReadFailure(runCli(args, scratchEnv), invalidFile, /NUL byte/);

  const cut = Buffer.concat([Buffer.from("*.log\n#"), Buffer.alloc(65528, 97), Buffer.from([0xf0, 0x9f])]);
  fs.writeFileSync(invalidFile, cut);
  for (const args of [
    ["audit", invalidFile, "--strict"],
    ["filter", binaryRoot, "--rules", invalidFile],
    ["explain", binaryRoot, "keep.log", "--rules", invalidFile, "--json"],
    ["diff", "--dir", binaryRoot, "--before", invalidFile, "--after", rootRule],
  ]) assertReadFailure(runCli(args, scratchEnv), invalidFile, /invalid UTF-8/);

  // A sibling skipped by the parser must still be checked in scan order.
  const sibling = writeFile("binary/z/.gitignore", Buffer.from([0xff]));
  writeFile("binary/zz/.gitignore", "\0");
  fs.writeFileSync(invalidFile, Buffer.concat([cut, Buffer.from([0xa6, 0x8a])]));
  const skipped = probeRuleReads("keep.log", [invalidFile, sibling], {
    dir: binaryRoot, files: [invalidFile, sibling], closeFault: sibling,
  });
  assertReadFailure(skipped, sibling, /invalid UTF-8/);
  assertReadFailure(runCli(["diff", "--dir", binaryRoot, "--scope", ".", "--before", rootRule,
    "--after", invalidFile, "--json"], scratchEnv), sibling, /invalid UTF-8/);
  const literal = writeFile("literal/.gitignore", "\uFEFF\uFFFD.log\r\n");
  const valid = runCli(["explain", binaryRoot, "\uFFFD.log", "--rules", literal, "--json"]);
  assert.equal(valid.status, 0, valid.stderr);
  assert.equal(JSON.parse(valid.stdout).decision.verdict, "ignored");

  // 33. Check final files even when no rule changed, with stable text/JSON evidence.
  const releaseDir = path.join(tmpRoot, "manifest-root");
  const releasePolicy = writeFile("policy.json", JSON.stringify({
    required: ["/LICENSE", "dist/**/*.js", "/README.md"],
    forbidden: [".env", "*.key", "secrets/**"],
  }));
  writeFile("manifest-root/.gitignore", "dist/**\n!dist/main.js\nREADME.md\n*.key\n");
  writeFile("manifest-root/sub/LICENSE", "");
  writeFile("manifest-root/dist/main.js", "");
  writeFile("manifest-root/dist/.env", "");
  writeFile("manifest-root/README.md", "");
  writeFile("manifest-root/.env", "");
  writeFile("manifest-root/secrets/.gitignore", "!*.key\n");
  writeFile("manifest-root/secrets/sample.key", "");
  const verifyArgs = ["verify", releaseDir, "--policy", releasePolicy];
  const checkManifest = (args, status) => {
    const res = runCli(args, scratchEnv);
    assert.equal(res.status, status, res.stderr);
    assert.deepEqual(fs.readdirSync(scratch), []);
    if (status === 1) {
      assert.equal(res.stdout, "");
      assert.match(res.stderr, /verify:/);
    } else assert.equal(res.stderr, "");
    return res.stdout;
  };
  const actual = JSON.parse(checkManifest([...verifyArgs, "--json"], 2));
  assert.deepEqual(actual, {
    passed: false, included_files: 6, ignored_files: 2,
    missing: ["/LICENSE", "/README.md"], forbidden_count: 3,
    forbidden: [
      {path: ".env", pattern: ".env"},
      {path: "secrets/.gitignore", pattern: "secrets/**"},
      {path: "secrets/sample.key", pattern: "*.key"},
    ],
  });
  assert.match(checkManifest(verifyArgs, 2), /\[missing\] "\/LICENSE".*\[forbidden\] "\.env"/s);

  // Explanations must not alter the original totals, ordering or forbidden evidence.
  const explained = JSON.parse(checkManifest([...verifyArgs, "--explain", "--json"], 2));
  const {missing_details: details, ...base} = explained;
  assert.deepEqual(base, actual);
  assert.deepEqual(details.map(item => item.reason), ["not_found", "ignored"]);
  assert.equal(details[1].evidence.source.line, 3);

  const why = path.join(tmpRoot, "why");
  writeFile("why/.gitignore", "# root\nout/\n!out/a\n");
  writeFile("why/out/a", "");
  writeFile("why/LICENSE/child", "");
  writeFile("why/pkg/.gitignore", "# scoped\n*.tmp\n");
  writeFile("why/pkg/x.tmp", "");
  const whyArgs = ["verify", why, "--explain", "--policy", writeFile("why.json",
    JSON.stringify({required: ["/LICENSE", "./gone", "pkg/x.tmp", "out/a", "*.js"]}))];
  const reasons = JSON.parse(checkManifest([...whyArgs, "--json"], 2)).missing_details;
  assert.deepEqual(reasons.map(d => d.reason),
    ["is_directory", "not_found", "ignored", "blocked_by_ignored_parent", "no_included_match"]);
  assert.deepEqual(reasons[2].evidence.source,
    {file:"pkg/.gitignore", scope_dir:"pkg", line:2, raw_line:"*.tmp"});
  assert.equal(reasons[3].evidence.parent, "out");
  assert.equal(reasons[3].evidence.source.line, 2);
  assert.deepEqual(reasons[4], {pattern:"*.js", reason:"no_included_match"});
  assert.match(checkManifest(whyArgs, 2), /parent="out" via "\.gitignore":2 "out\/"/);
  assert.ok(!JSON.parse(checkManifest([...whyArgs, "--json", "--flat"], 2)).missing.includes("out/a"));

  // A plain file called dist previously satisfied dist/**. Only opt in for requirements.
  const contents = ["--policy", writeFile("contents.json", '{"required":["dist/**"]}'), "--json"];
  writeFile("plain/dist", "");
  const plainArgs = ["verify", path.join(tmpRoot, "plain"), ...contents];
  assert.equal(JSON.parse(checkManifest(plainArgs, 0)).passed, true);
  assert.deepEqual(JSON.parse(checkManifest([...plainArgs, "--strict-contents"], 2)).missing, ["dist/**"]);
  const strictArgs = ["verify", why, ...contents, "--strict-contents", "--explain"];
  fs.mkdirSync(path.join(why, "dist"));
  checkManifest(strictArgs, 2);
  writeFile("why/dist/app.js", "");
  assert.deepEqual(JSON.parse(checkManifest(strictArgs, 0)).missing_details, []);
  checkManifest([...strictArgs, "--explain"], 1);
  checkManifest([...strictArgs, "--strict-contents"], 1);

  // 34. Repair on disk and exercise explicit rules, case folding and pruning.
  writeFile("manifest-root/license", "");
  const releaseOverride = writeFile("override.ignore", ".env\nsecrets/\ndist/\n!dist/main.js\n");
  const fixed = [...verifyArgs, "--rules", releaseOverride, "--case-insensitive", "--json"];
  assert.deepEqual(JSON.parse(checkManifest(fixed, 2)).missing, ["dist/**/*.js"]);
  assert.equal(JSON.parse(checkManifest([...fixed, "--flat"], 0)).passed, true);
  writeFile("manifest-root/.releaseignore", ".env\nsecrets/\n");
  assert.match(checkManifest([...verifyArgs, "--case-insensitive", "--ignore-name", ".releaseignore"], 0), /^PASS /);

  // 35. Invalid policy, ignore syntax, encoding, arguments and scan failures never publish.
  const broken = writeFile("broken.ignore", "bad[\n");
  const typo = writeFile("typo.json", '{"required":["x"],"forbiden":["y"]}');
  for (const args of [
    ["verify", releaseDir, "--policy", typo],
    ["verify", releaseDir, "--policy", invalidFile],
    ["verify", releaseDir, "--policy", "--json"],
    ["verify", path.join(tmpRoot, "absent"), "--policy", releasePolicy],
    [...verifyArgs, "--rules", broken], [...verifyArgs, "--policy", typo],
    [...fixed, "--ignore-name", ".custom"],
  ]) checkManifest(args, 1);

  // 36. Cross the 512-entry batch and 64 KiB spool boundaries with multibyte paths.
  const many = path.join(tmpRoot, "manifest-many");
  const manyPolicy = writeFile("many.json", '{"required":["/验收-终点"],"forbidden":["*.key"]}');
  for (let i = 0; i < 1024; i++) writeFile("manifest-many/样本-文件-" + "a".repeat(32) + String(i).padStart(4, "0") + "-密钥-文件.key", "");
  writeFile("manifest-many/验收-终点", "");
  const largeManifest = JSON.parse(checkManifest(["verify", many, "--policy", manyPolicy, "--json"], 2));
  assert.equal(largeManifest.included_files, 1025);
  assert.deepEqual(largeManifest.missing, []);
  assert.equal(largeManifest.forbidden_count, 1024);
  assert.deepEqual(largeManifest.forbidden.map(h => h.path), fs.readdirSync(many).sort().filter(n => n.endsWith(".key")));
  // 37. Exercise all batch readers with one-byte reads, including BOM, CRLF and a four-byte scalar.
  const splitDir = path.dirname(splitRule);
  writeFile("byte-boundary/" + splitTarget, "");
  fs.writeFileSync(splitRule, "\uFEFF*.log\r\n# note\r\n!" + splitTarget);
  const batchPolicy = writeFile("batch.json", '{"required":["*.log"],"forbidden":["*.key"]}');
  const snapshot = writeFile("before.ignore", "*.log\n");
  for (const [args, files] of [
    [["filter", splitDir, "--json"], [splitRule]],
    [["verify", splitDir, "--policy", batchPolicy, "--json"], [splitRule]],
    [["audit", splitRule, "--strict", "--json"], [splitRule]],
    [["audit", ruleRoot, splitRule], [...readOrder, splitRule]],
    [["diff", "--dir", splitDir, "--before", snapshot, "--after", splitRule, "--json"], [snapshot, splitRule]],
    [["diff", "--dir", ruleRoot, "--scope", "z", "--before", snapshot, "--after", splitRule, "--json"],
      [snapshot, splitRule, rootRule, deepRule, lateRule]],
  ]) {
    const expected = runCli(args);
    assert.ok([0, 2].includes(expected.status), expected.stderr);
    const actual = probeRuleReads("", files, { files, args, readSize: 1 });
    for (const key of ["status", "stdout", "stderr"]) assert.equal(actual[key], expected[key]);
  }

  // 38. Validate even discarded comments. Later I/O faults outrank bad bytes;
  // invalid UTF-8 anywhere in the file still outranks an earlier NUL.
  const mixed = writeFile("mixed.ignore", Buffer.concat([Buffer.from("*.txt\n#\0"), Buffer.alloc(131072, 97), Buffer.from([255])]));
  const batchArgs = ["filter", splitDir, "--rules", mixed, "--json"];
  assertReadFailure(runCli(batchArgs, scratchEnv), mixed, /invalid UTF-8/);
  const lateFailure = probeRuleReads("", [mixed], {
    args: batchArgs, files: [mixed], faults: { [mixed]: 2 },
  });
  assertReadFailure(lateFailure, mixed, /rule read fault/);
  // 39. A failed sink overrides successful and policy/strict exit codes.
  const sinkFault = writeFile("sink-fault.cjs", `
    process.stdout.write = () => {
      setImmediate(() => process.stdout.emit("error", new Error("sink closed")));
      return false;
    };
  `);
  for (const args of [
    ["filter", large, "--json"], ["audit", warningDir, "--strict", "--json"],
    ["diff", "--dir", repoDir, "--before", beforeFile, "--after", afterFile],
    ["verify", many, "--policy", manyPolicy, "--json"],
  ]) {
    const fault = runCli(args, scratchEnv, ["--require", sinkFault]);
    assert.equal(fault.status, 1, fault.stderr);
    assert.equal(fault.stdout, "");
    assert.equal(fault.stderr, args[0] + ": sink closed\n");
    assert.deepEqual(fs.readdirSync(scratch), []);
  }

  // 40. A failed disk spill must not publish an incomplete manifest.
  const spillFault = writeFile("spill-fault.cjs", `
    const fs = require("node:fs"), write = fs.writeFileSync;
    fs.writeFileSync = (fd, ...args) => {
      if (typeof fd === "number") throw new Error("spool full");
      return write(fd, ...args);
    };
  `);
  const spill = runCli(["verify", many, "--policy", manyPolicy, "--json"], scratchEnv, ["--require", spillFault]);
  assert.equal(spill.status, 1, spill.stderr);
  assert.equal(spill.stdout, "");
  assert.equal(spill.stderr, "verify: spool full\n");
  assert.deepEqual(fs.readdirSync(scratch), []);
  // 46. A sidecar never changes machine output, exit status or the scanned tree.
  for (const [i, args, status] of [
    [0, verifyArgs, 2], [1, [...verifyArgs, "--json"], 2], [2, whyArgs, 2],
    [3, strictArgs, 0], [4, ["verify", many, "--policy", manyPolicy, "--json"], 2],
  ]) {
    const target = path.join(tmpRoot, "review-" + i + ".html");
    const options = [...args, "--html", target];
    const reference = checkManifest(args, status);
    assert.equal(checkManifest(options, status), reference);
    const html = fs.readFileSync(target, "utf8");
    assert.ok(html.startsWith("<!doctype html>"));
    assert.ok(html.includes(status === 2 ? "清单未通过" : "清单通过"));
    assert.ok(!html.includes(tmpRoot));
    if (i === 2) assert.ok(html.includes("pkg/.gitignore · 第 2 行"));
    if (i === 4) {
      assert.equal(html.match(/data-kind="ban"/g).length, 150);
      assert.ok(html.includes("仅展示每类前 150 项"));
      assert.equal(JSON.parse(reference).forbidden.length, 1024);
    }
    checkManifest(options, 1);
    assert.equal(fs.readFileSync(target, "utf8"), html);
  }
  for (const [dest, more] of [
    [path.join(releaseDir, "inside.html"), []],
    [path.join(tmpRoot, "invalid.html"), ["--rules", broken]],
    [path.join(tmpRoot, "duplicate.html"), ["--html", path.join(tmpRoot,"second.html")]],
  ]) {
    checkManifest([...verifyArgs, "--html", dest, ...more], 1);
    assert.equal(fs.existsSync(dest), false);
  }
  assert.equal(fs.existsSync(path.join(tmpRoot,"second.html")), false);
  assert.ok(!fs.readdirSync(tmpRoot).some(n=>n.startsWith(".sievepath-review-")));

  // 47. Explicit help works without project inputs. It cannot mask a bad CI command.
  for (const cmd of ["verify","audit","filter","explain","diff","demo"]) {
    const help = runCli([cmd, "--help"]);
    assert.equal(help.status, 0);
    assert.ok(help.stdout.startsWith(cmd + " ") && help.stdout.includes("Exit 0"));
  }
  checkManifest([...verifyArgs, "--help"], 1);
  const demoPage = path.join(tmpRoot, "demo.html");
  const demo = runCli(["demo", "--html", demoPage]);
  assert.equal(demo.status, 0, demo.stderr);
  assert.match(demo.stdout, /Before\nFAIL .*After\nPASS /s);
  assert.ok(fs.readFileSync(demoPage,"utf8").includes("9 个判定未变"));
  assert.equal(runCli(["demo","--html",demoPage]).status, 1);
  assert.equal(runCli(["demo","--html","--bad.html"]).status, 1);

  function expectUsageError(args, reason) {
    const result = runCli(args, scratchEnv);
    assert.equal(result.status, 1, JSON.stringify(args));
    assert.equal(result.stdout, "");
    assert.match(result.stderr, reason);
    assert.deepEqual(fs.readdirSync(scratch), []);
  }

  // 48. A global help prefix must not turn a failed release check into a pass.
  const skippedReport = path.join(tmpRoot, "skipped.html");
  for (const flag of ["--help", "-h"]) {
    const help = runCli([flag]);
    assert.equal(help.status, 0);
    assert.match(help.stdout, /Usage:/);
    expectUsageError([flag, ...verifyArgs, "--html", skippedReport], /must be used alone/);
    assert.equal(fs.existsSync(skippedReport), false);
  }

  // 49. Empty environment variables cannot shift the scan root or target.
  for (const args of [
    ["filter", "", repoDir, "--json"],
    ["explain", repoDir, "", "debug.log"],
    ["audit", repoDir, "", "--strict"],
  ]) expectUsageError(args, /non-empty/);

  // 50. Discovery takes a literal platform file name, never a glob.
  if (process.platform === "win32") {
    for (const args of [["filter", repoDir], ["explain", repoDir, "debug.log"],
      ["audit", repoDir, "--strict"], verifyArgs]) {
      for (const name of ["*.ignore", "C:.gitignore"]) {
        expectUsageError([...args, "--ignore-name", name], /--ignore-name expects/);
      }
    }
  } else {
    const literalDir = fs.mkdtempSync(path.join(tmpRoot, "literal-name-"));
    fs.writeFileSync(path.join(literalDir, "*.ignore"), "private.log\n");
    fs.writeFileSync(path.join(literalDir, "private.log"), "");
    const literalName = runCli(["filter", literalDir, "--ignore-name", "*.ignore"]);
    assert.equal(literalName.status, 0, literalName.stderr);
    assert.equal(literalName.stdout.trim(), "*.ignore");
  }

  // 51. Preserve snapshot output byte for byte and warn only on an override.
  const snapshotFlags = ["--rules", writeFile("only-tmp.ignore", "*.tmp\n")];
  const discover = ["--ignore-name", ".gitignore"];
  for (const args of [["filter", repoDir, "--json"], ["explain", repoDir, "debug.log"]]) {
    const single = runCli([...args, ...snapshotFlags]);
    const local = runCli([...args, ...discover]);
    for (const result of [single, local]) {
      assert.equal(result.status, 0, result.stderr);
      assert.equal(result.stderr, "");
    }
    assert.notEqual(single.stdout, local.stdout);
    for (const flags of [[...discover, ...snapshotFlags], [...snapshotFlags, ...discover]]) {
      const both = runCli([...args, ...flags]);
      assert.equal(both.status, 0, both.stderr);
      assert.equal(both.stdout, single.stdout);
      assert.match(both.stderr, /warning: --rules overrides --ignore-name/);
    }
  }
  expectUsageError([...verifyArgs, ...snapshotFlags, ...discover], /mutually exclusive/);
  console.log("CLI verification passed (51 end-to-end scenarios).");
} finally {
  assert.equal(path.dirname(fs.realpathSync(tmpRoot)), tempParent);
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}
