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
