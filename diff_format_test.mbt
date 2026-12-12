///|
test "compare_rulesets quantifies newly ignored and newly included entries" {
  let before = @sievepath.RuleSet::from_gitignore("*.log\ndist/\n").unwrap()
  let after = @sievepath.RuleSet::from_gitignore(
    "*.log\n*.tmp\ndist/*\n!dist/manifest.json\n",
  ).unwrap()

  let impact = @sievepath.compare_rulesets_paths(before, after, [
    "src/main.mbt", "debug.log", "scratch.tmp", "dist/bundle.js", "dist/manifest.json",
  ])
  assert_true(impact.has_changes())
  assert_eq(impact.newly_ignored.length(), 1)
  assert_eq(impact.newly_ignored[0].path, "scratch.tmp")
  assert_eq(impact.newly_included.length(), 1)
  assert_eq(impact.newly_included[0].path, "dist/manifest.json")
  assert_eq(impact.unchanged_included, 1)
  assert_eq(impact.unchanged_ignored, 2)
}

///|
test "JSON and text formatters escape special characters and include structured fields" {
  let rules = @sievepath.RuleSet::from_gitignore("dist/\n!dist/\"quoted\".js\n").unwrap()

  let detail = rules.explain_detailed("dist/\"quoted\".js").unwrap()
  let detail_json = detail.to_json_string()
  assert_true(detail_json.contains("\"blocked_by_ignored_parent\""))
  assert_true(detail_json.contains("\\\"quoted\\\""))
  assert_true(detail_json.contains("\"blocked_negations\""))

  let detail_text = detail.to_text()
  assert_true(detail_text.contains("Blocked negations:"))
  assert_true(detail_text.contains("dist"))

  let audit = rules.audit()
  let audit_json = audit.to_json_string()
  assert_true(audit_json.contains("\"unreachable_negation\""))
  assert_true(audit_json.contains("\"error_count\":1"))
  assert_true(audit.to_text().contains("[error][unreachable_negation]"))

  let filter = rules.filter_paths(["src/a.mbt", "dist/x.js"])
  let filter_json = filter.to_json_string()
  assert_true(filter_json.contains("\"included_count\":1"))
  assert_true(filter_json.contains("\"ignored_count\":1"))

  let after = @sievepath.RuleSet::from_gitignore(
    "dist/*\n!dist/\"quoted\".js\n",
  ).unwrap()
  let impact = @sievepath.compare_rulesets_paths(rules, after, [
    "dist/\"quoted\".js",
  ])
  let impact_json = impact.to_json_string()
  assert_true(impact_json.contains("\"newly_included\""))
  assert_true(impact.to_text().contains("Newly included:"))
}

///|
test "filter JSON chunks preserve entry ordering, escapes, and the invalid section" {
  let rules = @sievepath.RuleSet::from_gitignore("dist/\n*.tmp\n").unwrap()
  let paths = ["../bad", "keep/🦊\t\"quote\".txt"]
  for i = 0; i < 300; i = i + 1 {
    paths.push("dist/part-\{i}.tmp")
    paths.push("src/part-\{i}.txt")
  }
  let report = rules.filter_paths(paths)
  let joined = StringBuilder()
  let mut chunks = 0
  for chunk in report.json_chunks() {
    assert_false(chunk.is_empty())
    joined.write_string(chunk)
    chunks += 1
  }
  assert_true(chunks > 1)
  let json = joined.to_string()
  assert_eq(json, report.to_json_string())
  assert_true(json.contains("🦊\\t\\\"quote\\\""))
  assert_true(json.contains("\"raw\":\"../bad\""))
  assert_true(
    json.has_prefix(
      "{\"included_count\":301,\"ignored_count\":300,\"invalid_count\":1,",
    ),
  )
  assert_true(json.has_suffix("]}"))
}

///|
test "diff applies each rule set's path separators and retains tracing" {
  let normal = @sievepath.RuleSet::from_gitignore("box/item.txt\n").unwrap()
  let posix = @sievepath.RuleSet::from_gitignore(
    "box/item.txt\n",
    options=@sievepath.EvalOptions::default().with_posix_paths(),
  ).unwrap()
  let report = @sievepath.compare_rulesets_paths(normal, posix, [
    "box\\item.txt",
  ])
  assert_eq(report.newly_included.length(), 1)
  let change = report.newly_included[0]
  assert_eq(change.before.path, "box/item.txt")
  assert_eq(change.after.path, "box\\item.txt")
  let reversed = @sievepath.compare_rulesets_paths(posix, normal, [
    "box\\item.txt",
  ])
  assert_eq(reversed.newly_ignored[0].path, "box\\item.txt")
}

///|
fn assert_impact_matches_explain(
  before : @sievepath.RuleSet,
  after : @sievepath.RuleSet,
  paths : Array[String],
) -> @sievepath.ImpactReport raise {
  let report = @sievepath.compare_rulesets_paths(before, after, paths)
  let invalid = []
  let mut ignored = 0
  let mut included = 0
  let mut stayed_ignored = 0
  let mut stayed_included = 0
  for path in paths {
    let left = match before.explain(path) {
      Ok(left) => left
      Err(error) => {
        invalid.push((path, error))
        continue
      }
    }
    let right = match after.explain(path) {
      Ok(right) => right
      Err(error) => {
        invalid.push((path, error))
        continue
      }
    }
    let item = match (left.verdict, right.verdict) {
      (@sievepath.Included, @sievepath.Ignored) => {
        let item = report.newly_ignored[ignored]
        ignored += 1
        item
      }
      (@sievepath.Ignored, @sievepath.Included) => {
        let item = report.newly_included[included]
        included += 1
        item
      }
      (@sievepath.Ignored, @sievepath.Ignored) => {
        stayed_ignored += 1
        continue
      }
      (@sievepath.Included, @sievepath.Included) => {
        stayed_included += 1
        continue
      }
    }
    assert_eq((item.path, item.is_dir), (left.path, left.is_dir))
    assert_eq(item.before, left)
    assert_eq(item.after, right)
  }
  assert_eq(report.total_entries, paths.length())
  assert_eq(report.newly_ignored.length(), ignored)
  assert_eq(report.newly_included.length(), included)
  assert_eq(report.unchanged_ignored, stayed_ignored)
  assert_eq(report.unchanged_included, stayed_included)
  assert_eq(report.invalid_paths, invalid)
  report
}

///|
test "diff caches before and after parent decisions independently" {
  let before = @sievepath.RuleSet::from_gitignore("cache/\n").unwrap()
  let after = @sievepath.RuleSet::from_gitignore("logs/\n").unwrap()
  let report = assert_impact_matches_explain(before, after, [
    "cache/a", "logs/a", "cache/", "logs/", "cache/b", "logs/b", "../bad", "ok",
  ])
  assert_eq(report.newly_ignored.length(), 3)
  assert_eq(report.newly_included.length(), 3)
  report.newly_included[0].before.trace.clear()
  report.newly_ignored[0].after.trace.clear()
  assert_eq(report.newly_included[1].before.trace.length(), 1)
  assert_eq(report.newly_included[2].before.trace.length(), 1)
  assert_eq(report.newly_ignored[1].after.trace.length(), 1)
  assert_eq(report.newly_ignored[2].after.trace.length(), 1)
}

///|
test "diff agrees with per-path explanations across asymmetric options" {
  let before = @sievepath.RuleSet::from_gitignore(
    "DIST/\n",
    options=@sievepath.EvalOptions::new(case_sensitive=false),
  ).unwrap()
  let after = @sievepath.RuleSet::from_gitignore(
    "Dist/\n!Dist/keep.txt\n",
    options=@sievepath.EvalOptions::new(prune_ignored_dirs=false).with_posix_paths(),
  ).unwrap()
  let paths = [
    "Dist/", "Dist/keep.txt", "Dist/drop.txt", "dist/drop.txt", "Dist\\keep.txt",
    "Dist\\", "dist\\..\\..\\bad",
  ]
  let report = assert_impact_matches_explain(before, after, paths)
  assert_true(report.newly_included.length() > 1)
  assert_eq(report.invalid_paths.length(), 1)
  let reversed = assert_impact_matches_explain(after, before, paths)
  assert_eq(reversed.invalid_paths, report.invalid_paths)
}

///|
test "impact output chunks preserve JSON grouping and text line layout" {
  let before = @sievepath.RuleSet::from_gitignore("input/\n").unwrap()
  let after = @sievepath.RuleSet::from_gitignore("output/\n").unwrap()
  let paths = ["input/", "output/", "plain", "../bad"]
  for i in 0..<300 {
    paths.push("input/🦊\t\"item-\{i}\".txt")
    paths.push("output/item-\{i}.txt")
  }
  let report = @sievepath.compare_rulesets_paths(before, after, paths)
  let (ignored, included, invalid) = report.json_records()
  let chunks = @sievepath.impact_json_chunks(
    report.counts(),
    (
      ignored.intersperse(","),
      included.intersperse(","),
      invalid.intersperse(","),
    ),
  )
  let joined = StringBuilder()
  let mut count = 0
  for chunk in chunks {
    assert_false(chunk.is_empty())
    joined.write_string(chunk)
    count += 1
  }
  let json = joined.to_string()
  assert_true(count > 1)
  assert_eq(json, report.to_json_string())
  assert_true(
    json.has_prefix(
      "{\"total_entries\":604,\"unchanged_included\":1,\"unchanged_ignored\":0,\"newly_ignored\":[{\"path\":\"output\",\"is_dir\":true,",
    ),
  )
  assert_true(
    json.contains("],\"newly_included\":[{\"path\":\"input\",\"is_dir\":true,"),
  )
  assert_true(json.contains("\"path\":\"input/🦊\\t\\\"item-299\\\".txt\""))
  assert_true(
    json.has_suffix(
      "],\"invalid_paths\":[{\"raw\":\"../bad\",\"error\":\"path escapes repository root via '..': ../bad\"}]}",
    ),
  )

  let (ignored_lines, included_lines) = report.text_records()
  let text = StringBuilder()
  for
    chunk in @sievepath.impact_text_chunks(
      report.counts(),
      (ignored_lines, included_lines),
    ) {
    text.write_string(chunk)
  }
  let result = text.to_string()
  assert_eq(result, report.to_text())
  assert_true(
    result.has_prefix(
      "Impact across 604 entries: +301 newly ignored, +301 newly included, 1 stayed included, 0 stayed ignored\nNewly ignored:\n  - output/\n  - output/item-0.txt",
    ),
  )
  assert_true(result.contains("\nNewly included:\n  + input/"))
  assert_true(result.has_suffix("\n  + input/🦊\t\"item-299\".txt"))
}

///|
test "empty audit chunks preserve both report envelopes without CLI newline" {
  let report = @sievepath.RuleSet::from_gitignore("# no rules\n")
    .unwrap()
    .audit()
  assert_eq(report.json_chunks().collect(), [
    "{\"rule_count\":0,\"error_count\":0,\"warning_count\":0,\"info_count\":0,\"findings\":[]}",
  ])
  assert_eq(report.text_chunks().collect(), [
    "Audited 0 rules: 0 error(s), 0 warning(s), 0 info",
  ])
}

///|
test "audit chunks preserve syntax-first order, related sources and Unicode across boundaries" {
  let input = StringBuilder()
  input.write_string("dist/\n")
  for n in 0..<512 {
    input.write_string("!dist/📁\t\"文件-\{n}\".log\r\n")
  }
  input.write_string("[bad\n")
  let report = @sievepath.RuleSet::from_gitignore(input.to_string())
    .unwrap()
    .audit()
  assert_eq(report.error_count, 513)
  let json_parts = report.json_chunks().collect()
  let text_parts = report.text_chunks().collect()
  for parts in [json_parts, text_parts] {
    assert_true(parts.length() > 1)
    assert_true(
      parts.all(chunk => chunk.length() > 0 && chunk.length() < 67000),
    )
  }
  let json = json_parts.join("")
  let text = text_parts.join("")
  assert_eq(json, report.to_json_string())
  assert_eq(text, report.to_text())
  assert_true(
    json.contains(
      "\"findings\":[{\"severity\":\"error\",\"kind\":\"syntax_error\"",
    ),
  )
  assert_true(
    json.contains(
      "\"line\":513,\"raw_line\":\"!dist/📁\\t\\\"文件-511\\\".log\\r\"",
    ),
  )
  assert_true(json.has_suffix("]}"))
  assert_true(
    text.has_prefix(
      "Audited 513 rules: 513 error(s), 0 warning(s), 0 info\n[error][syntax_error] .gitignore:514",
    ),
  )
  assert_true(
    text.contains(".gitignore:513 (`!dist/📁\t\"文件-511\".log\r`)"),
  )
  assert_true(text.contains("\n  related: .gitignore:1 (`dist/`)\n  hint: "))
  assert_false(text.has_suffix("\n"))
}
