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

///|
test "audit duplicate and shadow diagnostics stop at the nearest eligible rules" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "term\nterm\n!term\nterm\nterm\nbad[unclosed\n",
  ).unwrap()
  let report = rules.audit()
  assert_eq(report.rule_count, 5)
  assert_eq(report.error_count, 1)
  assert_eq(report.warning_count, 5)
  assert_eq(report.info_count, 0)
  assert_eq(
    report.findings.map(finding => {
      (
        finding.kind,
        finding.source.line,
        finding.related_source.map(source => source.line),
      )
    }),
    [
      (@sievepath.SyntaxError, 6, None),
      (@sievepath.ShadowedRule, 1, Some(3)),
      (@sievepath.DuplicateRule, 2, Some(1)),
      (@sievepath.ShadowedRule, 2, Some(3)),
      (@sievepath.ShadowedRule, 3, Some(4)),
      (@sievepath.DuplicateRule, 5, Some(4)),
    ],
  )
}

///|
test "audit picks the first shadow across pattern and universal wildcard matches" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "one/\n!one\nkeep\nkeep/\n*/\nkeep\n*\n",
  ).unwrap()
  assert_eq(
    rules.audit().findings.map(finding => {
      (
        finding.kind,
        finding.source.line,
        finding.related_source.map(source => source.line),
      )
    }),
    [
      (@sievepath.ShadowedRule, 1, Some(2)),
      (@sievepath.ShadowedRule, 2, Some(7)),
      (@sievepath.ShadowedRule, 3, Some(7)),
      (@sievepath.ShadowedRule, 4, Some(5)),
      (@sievepath.ShadowedRule, 5, Some(7)),
      (@sievepath.DuplicateRule, 6, Some(3)),
      (@sievepath.ShadowedRule, 6, Some(7)),
      (@sievepath.BroadWildcard, 7, None),
    ],
  )
}

///|
test "audit folds only ASCII in scopes and shadow keys and keeps duplicate patterns exact" {
  let upper = @sievepath.RuleFileInput::new(
    "UP/.gitignore", "UP", "FoO/\nÉ/\nexact\n",
  )
  let lower = @sievepath.RuleFileInput::new(
    "up/extra", "up", "foo/\nfoO\né\nexact\n",
  )
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  let rules = @sievepath.RuleSet::from_files([upper, lower], options~).unwrap()
  let report = rules.audit()
  assert_eq(report.findings.map(finding => finding.kind), [
    @sievepath.ShadowedRule,
    @sievepath.ShadowedRule,
    @sievepath.DuplicateRule,
  ])
  assert_eq(report.findings[0].source.file, "UP/.gitignore")
  assert_eq(report.findings[0].source.raw_line, "FoO/")
  assert_eq(report.findings[0].related_source.unwrap().raw_line, "foo/")
  assert_eq(report.findings[1].source.raw_line, "foo/")
  assert_eq(report.findings[1].related_source.unwrap().raw_line, "foO")
  assert_eq(report.findings[2].source.file, "up/extra")
  assert_eq(report.findings[2].source.line, 4)
  assert_eq(report.findings[2].related_source.unwrap().file, "UP/.gitignore")
  assert_eq(report.findings[2].related_source.unwrap().line, 3)
}

///|
test "audit scope coverage respects complete segments and descendant allowlists" {
  let app = @sievepath.RuleFileInput::new("app/.gitignore", "app", "*\n")
  let application = @sievepath.RuleFileInput::new(
    "application/.gitignore", "application", "!keep\n*\n",
  )
  let deep = @sievepath.RuleFileInput::new(
    "application/deep/.gitignore", "application/deep", "!keep\n",
  )
  let rules = @sievepath.RuleSet::from_files([deep, app, application]).unwrap()
  let report = rules.audit()
  assert_eq(
    report.findings.map(finding => (finding.kind, finding.source.file)),
    [
      (@sievepath.BroadWildcard, "app/.gitignore"),
      (@sievepath.RedundantNegation, "application/.gitignore"),
      (@sievepath.ShadowedRule, "application/.gitignore"),
      (@sievepath.UnreachableNegation, "application/deep/.gitignore"),
    ],
  )
  assert_eq(
    report.findings[3].related_source.unwrap().file,
    "application/.gitignore",
  )
  assert_eq(report.findings[3].related_source.unwrap().line, 2)
}
