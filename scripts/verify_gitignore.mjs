import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const cli = path.resolve(
  process.argv[2] ?? "_build/js/release/build/cmd/main/main.js",
);
assert.ok(fs.existsSync(cli), `CLI bundle not found at ${cli}`);

const distFiles = [
  "dist/drop.wasm",
  "dist/keep.wasm",
  "dist/sub/drop.wasm",
  "dist/sub/keep.wasm",
  "keep.wasm",
];

const cases = [
  {
    name: "folded candidates retain literal bracket members and escaped uppercase bytes",
    fold: true,
    rules: {
      ".gitignore": "one/[A].txt\ntwo/[!A].txt\nthree/\\A.txt\nfour/[A-Z].txt\nfive/[A]/\n*.log\n",
      "five/a/.gitignore": "![a].log\n",
    },
    files: ["one/a.txt", "one/sub.txt", "two/A.txt", "three/a.txt", "four/a.txt", "five/a/A.log"],
    kept: ["one/a.txt", "one/sub.txt", "three/a.txt", "five/a/A.log"],
  },
  {
    name: "later duplicate reinstates ignore after a narrower exception",
    rules: { ".gitignore": "*.log\n!keep.log\n*.log\n" },
    files: ["keep.log", "sub/keep.log", "other.log", "main.mbt"],
    kept: ["main.mbt"],
  },
  {
    name: "removing the earlier occurrence preserves the final decision",
    rules: { ".gitignore": "!keep.log\n*.log\n" },
    files: ["keep.log", "sub/keep.log", "other.log", "main.mbt"],
    kept: ["main.mbt"],
  },
  {
    name: "class slashes anchor a rule to its own directory",
    rules: { "src/.gitignore": "[!/]*.txt\n[a\\/].log\n" },
    files: ["a.txt", "src/a.txt", "src/sub/a.txt", "src/a.log", "src/b.log", "src/sub/a.log"],
    kept: ["a.txt", "src/sub/a.txt", "src/b.log", "src/sub/a.log"],
  },
  {
    name: "wildcard parent blocks the file exception",
    rules: { ".gitignore": "logs/*/\n!logs/*/keep.log\n" },
    files: ["logs/api/keep.log", "logs/web/keep.log", "logs/keep.log"],
    kept: ["logs/keep.log"],
  },
  {
    name: "opening one wildcard parent leaves its sibling blocked",
    rules: { ".gitignore": "logs/*/\n!logs/*/keep.log\n!logs/api/\n" },
    files: ["logs/api/keep.log", "logs/web/keep.log", "logs/keep.log"],
    kept: ["logs/api/keep.log", "logs/keep.log"],
  },
  {
    name: "whole multi-star segments span zero, one or many directories",
    rules: { ".gitignore": "a/***/y\n****/drop.txt\n!a/i/*****/y\n" },
    files: ["a/y", "a/i/y", "a/i/j/y", "b/y", "drop.txt", "b/drop.txt", "a/i/drop.txt"],
    kept: ["a/i/y", "a/i/j/y", "b/y"],
  },
  {
    name: "a trailing multi-star excludes contents but not the parent",
    rules: { ".gitignore": "dist/****\n!dist/keep.wasm\n" },
    files: distFiles,
    kept: ["dist/keep.wasm", "keep.wasm"],
  },
  {
    name: "escaped separator requires depth and embedded stars stay local",
    rules: { "pkg/.gitignore": "a/***\\/y\nb/i***/z\n" },
    files: ["pkg/a/y", "pkg/a/i/y", "pkg/a/i/j/y", "pkg/b/item/z", "pkg/b/i/j/z", "a/i/y"],
    kept: ["pkg/a/y", "pkg/b/i/j/z", "a/i/y"],
  },
  {
    name: "ignore contents and keep a direct child",
    rules: { ".gitignore": "dist/**\n!dist/keep.wasm\n" },
    files: distFiles,
    kept: ["dist/keep.wasm", "keep.wasm"],
  },
  {
    name: "ignoring the parent blocks a direct child exception",
    rules: { ".gitignore": "dist/\n!dist/keep.wasm\n" },
    files: distFiles,
    kept: ["keep.wasm"],
  },
  {
    name: "a descendant directory can still block its child exception",
    rules: { ".gitignore": "dist/**\n!dist/sub/keep.wasm\n" },
    files: distFiles,
    kept: ["keep.wasm"],
  },
  {
    name: "reopen the descendant directory before keeping its child",
    rules: { ".gitignore": "dist/**\n!dist/sub/\n!dist/sub/keep.wasm\n" },
    files: distFiles,
    kept: ["dist/sub/keep.wasm", "keep.wasm"],
  },
  {
    name: "a middle globstar still spans zero or more segments",
    rules: {
      ".gitignore": "apps/**/dist/**\n!apps/dist/keep.wasm\n!apps/web/dist/keep.wasm\n",
    },
    files: [
      "apps/dist/drop.wasm",
      "apps/dist/keep.wasm",
      "apps/web/dist/drop.wasm",
      "apps/web/dist/keep.wasm",
      "other/apps/dist/drop.wasm",
    ],
    kept: ["apps/dist/keep.wasm", "apps/web/dist/keep.wasm", "other/apps/dist/drop.wasm"],
  },
  {
    name: "nested rules apply only within their scope and can override the root",
    rules: {
      ".gitignore": "keep.wasm\n",
      "lib/.gitignore": "dist/**\n!dist/keep.wasm\n",
    },
    files: ["dist/drop.wasm", "dist/keep.wasm", "lib/dist/drop.wasm", "lib/dist/keep.wasm"],
    kept: ["dist/drop.wasm", "lib/dist/keep.wasm"],
  },
  {
    name: "a directory-only trailing globstar leaves direct files alone",
    rules: { ".gitignore": "dist/**/\n" },
    files: distFiles,
    kept: ["dist/drop.wasm", "dist/keep.wasm", "keep.wasm"],
  },
  {
    name: "UTF-8 BOM and CRLF on both root and nested rule files",
    rules: {
      ".gitignore": "\uFEFF*.log\r\n",
      "docs/.gitignore": "\uFEFF!keep.log\r\n",
    },
    files: ["app.log", "keep.log", "docs/app.log", "docs/keep.log", "docs/readme.md"],
    kept: ["docs/keep.log", "docs/readme.md"],
  },
  {
    name: "BOM before a first-line comment, literal U+FEFF on the next line",
    rules: { ".gitignore": "\uFEFF# comment\n\uFEFFmarked.log\n" },
    files: ["# comment", "marked.log", "\uFEFFmarked.log"],
    kept: ["# comment", "marked.log"],
  },
  {
    name: "POSIX bracket classes match ASCII names without swallowing brackets",
    rules: {
      ".gitignore": "release-[[:digit:]].zip\nlogs/[![:digit:]].log\ncache/[x[:xdigit:]].tmp\nbad-[![:unknown:]x].tmp\n",
    },
    files: [
      "release-7.zip", "release-d].zip", "logs/7.log", "logs/q.log",
      "cache/F.tmp", "cache/g.tmp", "cache/x.tmp", "bad-q.tmp",
    ],
    kept: ["release-d].zip", "logs/7.log", "cache/g.tmp", "bad-q.tmp"],
  },
  {
    name: "repeated separators in rules do not exclude ordinary directories or files",
    rules: { ".gitignore": "dist//keep.wasm\n//dist/public.wasm\ndist/sub//\n" },
    files: ["dist/keep.wasm", "dist/public.wasm", "dist/sub/keep.wasm"],
    kept: ["dist/keep.wasm", "dist/public.wasm", "dist/sub/keep.wasm"],
  },
  {
    name: "an escaped interior slash still separates path segments",
    rules: { ".gitignore": "dist\\/drop.wasm\n\\/dist/keep.wasm\n" },
    files: ["dist/drop.wasm", "dist/keep.wasm", "src/dist/drop.wasm"],
    kept: ["dist/keep.wasm", "src/dist/drop.wasm"],
  },
  {
    name: "question marks count UTF-8 bytes across ASCII, accented, CJK and supplementary names",
    rules: { ".gitignore": "one/?.log\ntwo/??.log\nthree/???.log\nfour/????.log\n" },
    files: [
      "one/a.log", "one/é.log", "one/测.log", "two/é.log", "two/测.log",
      "three/测.log", "three/🦊.log", "four/🦊.log", "four/测.log",
    ],
    kept: ["one/é.log", "one/测.log", "two/测.log", "three/🦊.log", "four/测.log"],
  },
  {
    name: "UTF-8 byte classes and Unicode literals coexist with directory scopes",
    rules: {
      ".gitignore": "single/[é].log\ndouble/[é][é].log\n否定/[!0-9][!0-9].log\n日志/测?.tmp\n",
      "日志/.gitignore": "!测a.tmp\n",
    },
    files: [
      "single/é.log", "single/e.log", "double/é.log", "double/ee.log",
      "否定/é.log", "否定/15.log", "日志/测a.tmp", "日志/测b.tmp", "日志/测é.tmp",
    ],
    kept: ["single/é.log", "single/e.log", "double/ee.log", "否定/15.log", "日志/测a.tmp", "日志/测é.tmp"],
  },
];

if (process.platform !== "win32") {
  cases.push({
    name: "tabs alone form a literal Git pattern",
    rules: { ".gitignore": "\t  \r\n \t\r\n" },
    files: ["\t", " \t", "sub/\t", "x\t"],
    kept: ["x\t"],
  }, {
    name: "a literal tab in file and directory names survives the CLI scan",
    rules: {
      ".gitignore": "*.log\n",
      "logs\tdaily/.gitignore": "!keep.log\n",
    },
    files: [
      "keep\tname.txt", "logs\tdaily/keep.log", "logs\tdaily/drop.log",
      "logs\tother/keep.log",
    ],
    kept: ["keep\tname.txt", "logs\tdaily/keep.log"],
  }, {
    name: "literal backslashes stay distinct from directory separators and rule scopes",
    rules: {
      ".gitignore": "box/item.txt\nliteral\\\\drop.txt\nscope\\\\part/*\nscope/part/keep.txt\n",
      "scope\\part/.gitignore": "!keep.txt\n",
    },
    files: [
      "box/item.txt", "box\\item.txt", "literal/drop.txt", "literal\\drop.txt",
      "scope\\part/keep.txt", "scope\\part/drop.txt", "scope/part/keep.txt", "tail\\",
    ],
    kept: ["box\\item.txt", "literal/drop.txt", "scope\\part/keep.txt", "tail\\"],
  });
}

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
