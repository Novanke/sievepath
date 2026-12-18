// Run from the source checkout. Old build traces can invalidate moon coverage
// even with a separate target directory. Use an isolated source tree instead.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const root = fs.realpathSync(os.tmpdir());
const cwd = fs.mkdtempSync(path.join(root, "sievepath-coverage-"));
const moon = (...args) => execFileSync("moon", args, { cwd, encoding: "utf8" });
const floor = 94;
try {
  const files = execFileSync("git", [
    "ls-files", "-z", "--cached", "--others", "--exclude-standard",
    "--", "*.mbt", "moon.mod", "moon.pkg", "*/moon.pkg",
  ], { encoding: "utf8" });
  for (const file of files.split("\0").filter(Boolean)) {
    if (!fs.existsSync(file)) continue; // unstaged deletion
    const dest = path.join(cwd, file);
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.copyFileSync(file, dest);
  }
  process.stdout.write(moon("test", "--target", "js", "--enable-coverage", "--deny-warn"));
  const rows = [], details = [];
  for (const [name, pkg] of [
    ["Core", "Novanke/sievepath"], ["CLI", "Novanke/sievepath/cmd/main"], ["All", ""],
  ]) {
    const report = moon("coverage", "report", "-f", "summary", ...(pkg ? ["-p", pkg] : [])).trim();
    const match = report.match(/(?:^|\n)Total:\s*(\d+)\/(\d+)$/);
    if (!match || +match[2] === 0 || +match[1] > +match[2]) throw Error("Invalid coverage report for " + name);
    const [, hits, total] = match;
    const ok = 100 * hits >= floor * total;
    const gate = name === "Core" ? (ok ? "PASS" : "FAIL") + " (>= " + floor + "%)" : "Report only";
    if (name === "Core" && !ok) process.exitCode = 1;
    rows.push("| " + [name, hits + "/" + total, (100 * hits / total).toFixed(2) + "%", gate].join(" | ") + " |");
    if (!pkg) details.push(...report.split(/\r?\n/).map(line => "    " + line));
  }
  const summary = [
    "## MoonBit JS unit coverage", "",
    "| Scope | Lines | Coverage | Gate |", "| --- | ---: | ---: | --- |", ...rows, "",
    "All includes examples and development drivers. Separate CLI processes are tested independently.", "",
    "<details><summary>Per-file coverage</summary>", "", ...details, "", "</details>", "",
  ].join("\n");
  console.log(summary);
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary);
} finally {
  if (fs.realpathSync(cwd) !== cwd || path.dirname(cwd) !== root) throw Error("Coverage directory moved");
  fs.rmSync(cwd, { recursive: true, force: true });
}
