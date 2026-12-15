///|
test "audit batch keeps independent findings even for equal project labels" {
  let clean = @sievepath.RuleSet::from_gitignore("*.log").unwrap().audit()
  let warning = @sievepath.RuleSet::from_gitignore("*.log\n*.log")
    .unwrap()
    .audit()
  let entries = [("app", clean), ("app", warning)]
  let batch = @sievepath.AuditBatch::new(entries)
  entries.clear()
  assert_eq(batch.project_count, 2)
  assert_eq(batch.rule_count, 3L)
  assert_eq(batch.warning_count, 1L)
  assert_false(batch.failed())
  assert_true(batch.failed(strict=true))
  let json = batch.json_chunks().collect().join("")
  assert_true(json.contains("\"report\":" + clean.to_json_string() + "},"))
  assert_true(json.contains("\"report\":" + warning.to_json_string() + "}]}"))
  assert_eq(batch.json_chunks().collect().join(""), json)
}

///|
test "independent audit errors do not hide later projects" {
  let broken = @sievepath.RuleSet::from_gitignore("logs/*/\n!logs/*/keep")
    .unwrap()
    .audit()
  let clean = @sievepath.RuleSet::from_gitignore("*.tmp").unwrap().audit()
  let batch = @sievepath.AuditBatch::new([("a\n\"x", broken), ("b", clean)])
  assert_true(batch.failed())
  assert_eq(batch.error_count, 1L)
  let text = batch.text_chunks().collect().join("")
  assert_true(text.contains("Project \"a\\n\\\"x\""))
  assert_true(text.has_suffix(clean.to_text()))
  let json = batch.json_chunks().collect().join("")
  assert_true(json.contains("\"target\":\"a\\n\\\"x\""))
  assert_true(json.contains(broken.to_json_string()))
}

///|
test "empty audit batch has no phantom projects" {
  let batch = @sievepath.AuditBatch::new([])
  assert_false(batch.failed(strict=true))
  assert_eq(
    batch.json_chunks().collect().join(""),
    "{\"project_count\":0,\"rule_count\":0,\"error_count\":0,\"warning_count\":0,\"info_count\":0,\"projects\":[]}",
  )
}

///|
test "batch snapshot does not borrow the caller's mutable findings" {
  let report = @sievepath.RuleSet::from_gitignore("*.tmp\n*.tmp\n")
    .unwrap()
    .audit()
  let batch = @sievepath.AuditBatch::new([("a", report)])
  let json = batch.json_chunks().collect().join("")
  let text = batch.text_chunks().collect().join("")
  report.findings.clear()
  assert_true(batch.failed(strict=true))
  assert_eq(batch.json_chunks().collect().join(""), json)
  assert_eq(batch.text_chunks().collect().join(""), text)
}
