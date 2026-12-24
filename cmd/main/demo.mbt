///|
/// Keep the two runs on the same snapshot. All counts, causes and changed
/// paths come from the public SDK, including the paths unaffected by edits.
fn demo_report() -> (String, String) {
  let base = "dist/\n!dist/app.js\n*.map\n*.log\n*.tmp\n"
  let corrected = "dist/**\n!dist/app.js\n*.map\n*.log\n*.tmp\n.env\n*.key\n"
  let before = @sieve.RuleSet::from_gitignore(base, file=".gitignore").unwrap()
  let after = @sieve.RuleSet::from_gitignore(corrected, file=".gitignore").unwrap()
  let paths = [
    "dist/app.js", "dist/app.js.map", "dist/debug.js", "config/prod.key", ".env",
    "debug.log", "cache/build.tmp", "LICENSE", "README.md", "assets/icon.svg", "assets/main.css",
    "src/index.mbt",
  ]
  let entries = paths.map(path => @sieve.PathEntry::new(path))
  let policy = @sieve.ManifestPolicy::new(
      required=["dist/app.js", "/LICENSE"],
      forbidden=[".env", "*.key"],
    )
    .unwrap()
    .with_strict_contents()
  let left = policy.verify_explained(before, entries).unwrap()
  let right = policy.verify_explained(after, entries).unwrap()
  let diff = @sieve.compare_rulesets(before, after, entries)
  let rows = StringBuilder()
  for change in diff.newly_included {
    rows.write_string(
      "<tr><td><code>" +
      review_text(change.path) +
      "</code></td><td>忽略</td><td>纳入</td></tr>",
    )
  }
  for change in diff.newly_ignored {
    rows.write_string(
      "<tr><td><code>" +
      review_text(change.path) +
      "</code></td><td>纳入</td><td>忽略</td></tr>",
    )
  }
  let unchanged = diff.unchanged_ignored + diff.unchanged_included
  let intro =
    #|<div class="note"><b>示例任务</b> 发布 dist/app.js 和根目录许可证，同时排除 .env 与密钥。切换到「修复后」查看同一批文件的判定变化。</div>
  let changes =
    $|<div class="changes"><div><h2>路径变化</h2><p>同一批 \{diff.total_entries} 个文件，\{unchanged} 个判定未变。</p>
    $|<table><thead><tr><th>文件路径</th><th>修复前</th><th>修复后</th></tr></thead><tbody>\{rows.to_string()}</tbody></table></div>
    $|<div><h2>规则修改</h2><p>保留反选，先允许进入 dist 目录，再排除敏感文件。</p>
    $|<pre><del>− dist/</del><ins>+ dist/**</ins><span>  !dist/app.js</span><span>  *.map</span><span>  *.log</span><span>  *.tmp</span><ins>+ .env</ins><ins>+ *.key</ins></pre></div></div>
  let page = review_document([
    review_panel(
      left.report.summary,
      left.missing_details,
      left.report.forbidden,
      strict=true,
      extra=intro,
    ),
    review_panel(
      right.report.summary,
      right.missing_details,
      right.report.forbidden,
      strict=true,
      extra=changes,
    ),
  ])
  ("Before\n" + left.to_text() + "\n\nAfter\n" + right.to_text(), page)
}

///|
fn run_demo(args : Array[String]) -> Int32 {
  if args.length() != 1 &&
    !(args.length() == 3 &&
    args[1] == "--html" &&
    has_option_value(args, 1) &&
    valid_report_name(args[2])) {
    host_write_stderr("demo: expected demo [--html <new.html>]")
    return 1
  }
  let (report, page) = demo_report()
  if args.length() == 3 {
    let error = save_review(args[2], page, "")
    if error != "" {
      host_write_stderr("demo: " + error)
      return 1
    }
  }
  println(report)
  0
}
