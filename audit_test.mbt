///|
test "audit detects unreachable negation caused by ignored parent directory" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "dist/\n!dist/assets/logo.svg\n",
  ).unwrap()
  let report = rules.audit()
  assert_true(report.has_errors())
  assert_eq(report.error_count, 1)
  assert_eq(report.findings[0].kind, @sievepath.UnreachableNegation)
  assert_eq(report.findings[0].source.line, 2)
  assert_eq(report.findings[0].related_source.unwrap().line, 1)

  // 正确写法 `dist/*` + `!dist/assets/` + `!dist/assets/logo.svg` 不应误报
  let fixed = @sievepath.RuleSet::from_gitignore(
    "dist/*\n!dist/assets/\ndist/assets/*\n!dist/assets/logo.svg\n",
  ).unwrap()
  let fixed_report = fixed.audit()
  assert_false(fixed_report.has_errors())
  assert_eq(fixed_report.findings.length(), 0)
}

///|
test "audit detects shadowed, duplicate, redundant negation, broad wildcard, and backslash" {
  let content =
    #|!orphan.txt
    #|build/
    #|build
    #|*.log
    #|*.log
    #|src\output.js
    #|bad[unclosed
    #|*
  let rules = @sievepath.RuleSet::from_gitignore(content).unwrap()
  let report = rules.audit()

  let mut has_syntax = false
  let mut has_redundant = false
  let mut has_shadowed = false
  let mut has_duplicate = false
  let mut has_backslash = false
  let mut has_broad = false

  for f in report.findings {
    match f.kind {
      @sievepath.SyntaxError => has_syntax = true
      @sievepath.RedundantNegation => has_redundant = true
      @sievepath.ShadowedRule => has_shadowed = true
      @sievepath.DuplicateRule => has_duplicate = true
      @sievepath.BackslashPathSeparator => has_backslash = true
      @sievepath.BroadWildcard => has_broad = true
      _ => ()
    }
  }
  assert_true(has_syntax)
  assert_true(has_redundant)
  assert_true(has_shadowed)
  assert_true(has_duplicate)
  assert_true(has_backslash)
  assert_true(has_broad)
}

///|
test "audit allows universal wildcard allowlist pattern without false positives" {
  let allowlist = @sievepath.RuleSet::from_gitignore(
    "*\n!README.md\n!src/\n!src/**\n",
  ).unwrap()
  let report = allowlist.audit()
  assert_false(report.has_errors())
  for f in report.findings {
    assert_true(f.kind != @sievepath.BroadWildcard)
  }
}

///|
test "audit skips unreachable negation error in flat dockerignore mode" {
  let opts = @sievepath.EvalOptions::new(prune_ignored_dirs=false)
  let rules = @sievepath.RuleSet::from_gitignore(
    "dist/\n!dist/keep.js\n",
    options=opts,
  ).unwrap()
  let report = rules.audit()
  assert_false(report.has_errors())
}
