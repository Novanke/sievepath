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

///|
test "audit reuses the final directory verdict while preserving spelling and source" {
  let files = [
    @sievepath.RuleFileInput::new(
      ".gitignore", "", "Src/\n!src/\nSRC/out/\n!src/OUT/a.txt\n!Src/out/b.txt\n",
    ),
    @sievepath.RuleFileInput::new("src/.gitignore", "src", "out/\n!out/c.txt\n"),
    @sievepath.RuleFileInput::new(
      "src/out/.gitignore", "src/out", "!*/\n!d.txt\n",
    ),
  ]
  let opts = @sievepath.EvalOptions::new(case_sensitive=false)
  let report = @sievepath.RuleSet::from_files(files, options=opts)
    .unwrap()
    .audit()
  let errors = report.findings.filter(f => {
    f.kind == @sievepath.UnreachableNegation
  })
  assert_eq(errors.map(f => f.source.raw_line), [
    "!src/OUT/a.txt", "!Src/out/b.txt", "!out/c.txt", "!*/", "!d.txt",
  ])
  for error in errors {
    let blocker = error.related_source.unwrap()
    assert_eq(blocker.file, "src/.gitignore")
    assert_eq(blocker.line, 1)
  }
  assert_true(errors[0].message.contains("'src/OUT'"))
  assert_true(errors[1].message.contains("'Src/out'"))
  assert_true(errors[2].message.contains("'src/out'"))
}

///|
test "audit stops at the outermost blocker and keeps sibling scopes independent" {
  let files = [
    @sievepath.RuleFileInput::new(
      ".gitignore", "", "a/\na/b/\nc/b/\n!a/b/file\n!c/b/file\n!d/b/file\n!*/b/file\n",
    ),
    @sievepath.RuleFileInput::new("c/.gitignore", "c", "!b/\n!b/local\n"),
    @sievepath.RuleFileInput::new("d/.gitignore", "d", "b/\n"),
  ]
  let rules = @sievepath.RuleSet::from_files(files).unwrap()
  let errors = rules.audit().findings.filter(f => {
    f.kind == @sievepath.UnreachableNegation
  })
  assert_eq(errors.length(), 2)
  assert_eq(errors[0].source.line, 4)
  assert_eq(errors[0].related_source.unwrap().raw_line, "a/")
  assert_eq(errors[1].source.line, 6)
  assert_eq(errors[1].related_source.unwrap().file, "d/.gitignore")
}

///|
test "audit invalidates cached ancestor decisions between SDK calls" {
  let rules = @sievepath.RuleSet::from_gitignore("dist/\n!dist/a\n!dist/b\n").unwrap()
  assert_eq(rules.audit().error_count, 2)
  let reopened = @sievepath.RuleSet::from_gitignore("!dist/\n").unwrap()
  rules.rules.push(reopened.rules[0])
  assert_eq(rules.audit().error_count, 0)
}

///|
test "indexed blockers preserve last rule across fixed prefixes, names and wildcards" {
  let input = StringBuilder()
  input.write_string("!warmup/a/b/c/x\n")
  for i in 0..<64 {
    input.write_string("!packages/project-\{i}/out/keep.js\n")
  }
  input.write_string(
    "out/\n!packages/project-1/out/\npackages/project-2/o?t/\n",
  )
  input.write_string("packages/project-3/out/\n**/project-3/[o]ut/\n")
  input.write_string("packages/project-4/\n!packages/project-5/**\n")
  let report = @sievepath.RuleSet::from_gitignore(input.to_string())
    .unwrap()
    .audit()
  let errors = report.findings.filter(f => {
    f.kind == @sievepath.UnreachableNegation
  })
  assert_eq(errors.length(), 62)
  assert_eq(errors[0].source.line, 2)
  assert_eq(errors[0].related_source.unwrap().raw_line, "out/")
  assert_eq(errors[1].source.line, 4)
  assert_eq(
    errors[1].related_source.unwrap().raw_line,
    "packages/project-2/o?t/",
  )
  assert_eq(errors[2].related_source.unwrap().raw_line, "**/project-3/[o]ut/")
  assert_eq(errors[3].related_source.unwrap().raw_line, "packages/project-4/")
  assert_eq(errors[4].source.line, 8)
  assert_eq(errors[61].source.line, 65)
}

///|
test "indexed scoped rules preserve Unicode, escapes, case handling and directory ownership" {
  let scoped = StringBuilder()
  for i in 0..<40 {
    scoped.write_string("irrelevant-\{i}/\n")
  }
  scoped.write_string("!probe/a/b/c/test\n/资源/LOGS/\n!资源/logs/x\n")
  scoped.write_string(
    "图📁/\n!其他/图📁/x\nliteral\\*/\n!literal\\*/x\n",
  )
  scoped.write_string("!cache/\n!cache/keep\n")
  let files = [
    @sievepath.RuleFileInput::new(".gitignore", "", "子/cache/\n"),
    @sievepath.RuleFileInput::new("子/.gitignore", "子", scoped.to_string()),
    @sievepath.RuleFileInput::new("另/.gitignore", "另", "!资源/logs/x\n"),
  ]
  for sensitive in [true, false] {
    let options = @sievepath.EvalOptions::new(case_sensitive=sensitive)
    let report = @sievepath.RuleSet::from_files(files, options~)
      .unwrap()
      .audit()
    let errors = report.findings.filter(f => {
      f.kind == @sievepath.UnreachableNegation
    })
    let lines = errors.map(f => f.related_source.unwrap().line)
    assert_eq(lines, if sensitive { [44, 46] } else { [42, 44, 46] })
    assert_true(
      errors.all(f => f.related_source.unwrap().file == "子/.gitignore"),
    )
  }
}

///|
test "audit distinguishes literal hyphens, ranges and their negations" {
  for flat in [true, false] {
    let options = @sievepath.EvalOptions::new(prune_ignored_dirs=!flat)
    for
      text in [
        "[a\\-z].b\n[a-z].b", "[a-z].b\n[a\\-z].b", "[a\\-z].b\n![a-z].b", "[!a\\-z].b\n[!a-z].b",
        "[\\!ab].b\n[!ab].b", "src/[a\\-z]/\nsrc/[a-z]/",
      ] {
      let rules = @sievepath.RuleSet::from_gitignore(text, options~).unwrap()
      assert_eq(rules.audit().findings.length(), 0)
    }
  }
  let rules = @sievepath.RuleSet::from_gitignore("[a\\-z].b\n![a-z].b").unwrap()
  assert_eq(rules.is_ignored("-.b"), Ok(true))
  assert_eq(rules.is_ignored("b.b"), Ok(false))
}

///|
test "interleaved class keys preserve nearest duplicates, shadows and line numbers" {
  let report = @sievepath.RuleSet::from_gitignore(
      "[a\\-z].b\n[a-z].b\n[a\\-z].b\n![a-z].b\n",
    )
    .unwrap()
    .audit()
  assert_eq(
    report.findings.map(f => {
      (f.kind, f.source.line, f.related_source.unwrap().line)
    }),
    [(@sievepath.ShadowedRule, 2, 4), (@sievepath.DuplicateRule, 3, 1)],
  )
}

///|
test "case folding does not erase punctuation in mixed ASCII ranges" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  let rules = @sievepath.RuleSet::from_gitignore("[A-z].b\n![a-z].b", options~).unwrap()
  assert_eq(rules.is_ignored("_.b"), Ok(true))
  assert_eq(rules.is_ignored("A.b"), Ok(false))
  assert_eq(rules.audit().findings.length(), 0)
  let equivalent = @sievepath.RuleSet::from_gitignore(
    "[A-Z].b\n![a-z].b",
    options~,
  ).unwrap()
  assert_eq(equivalent.audit().findings[0].kind, @sievepath.ShadowedRule)
}

///|
test "audit proves mandatory child wildcard blockers and preserves sources" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "logs/*/\n!logs/*/keep.log\n!logs/api-?/nested/file\n!logs/[ab]/**/keep.log\n",
  ).unwrap()
  let report = rules.audit()
  assert_eq(report.error_count, 3)
  for i, finding in report.findings {
    assert_eq(finding.kind, @sievepath.UnreachableNegation)
    assert_eq(finding.source.line, i + 2)
    assert_eq(finding.related_source.unwrap().line, 1)
    assert_true(finding.message.contains("logs/*"))
  }
  assert_eq(rules.is_ignored("logs/api/keep.log"), Ok(true))
}

///|
test "audit allows partial reopenings, recursion with zero depth and flat mode" {
  for
    text in [
      "logs/*/\n!logs/*/keep\n!logs/api/", "logs/*/\n!logs/api/\n!logs/*/keep", "logs/*/\n!*/api/\n!logs/*/keep",
      "logs/*/\n!**/api/\n!logs/*/keep", "logs/*/\n!logs/**/keep", "logs/api/\n!logs/*/keep",
    ] {
    let rules = @sievepath.RuleSet::from_gitignore(text).unwrap()
    assert_eq(rules.audit().error_count, 0)
  }
  let flat = @sievepath.RuleSet::from_gitignore(
    "logs/*/\n!logs/*/keep",
    options=@sievepath.EvalOptions::new(prune_ignored_dirs=false),
  ).unwrap()
  assert_eq(flat.audit().error_count, 0)
  assert_eq(flat.is_ignored("logs/api/keep"), Ok(false))
}

///|
test "wildcard blockers use the last covering scope and respect local exceptions" {
  let opts = @sievepath.EvalOptions::new(case_sensitive=false)
  let root = @sievepath.RuleFileInput::new(
    ".gitignore", "", "LOGS/**\n!logs/*/keep\n",
  )
  let child_rules = @sievepath.RuleFileInput::new(
    "logs/.gitignore", "logs", "!api/\n*/\n!*/readme\n",
  )
  let rules = @sievepath.RuleSet::from_files([child_rules, root], options=opts).unwrap()
  let errors = rules.audit().findings.filter(f => {
    f.kind == @sievepath.UnreachableNegation
  })
  assert_eq(errors.length(), 2)
  for f in errors {
    assert_eq(f.related_source.unwrap().file, "logs/.gitignore")
    assert_eq(f.related_source.unwrap().line, 2)
  }
  let open = @sievepath.RuleFileInput::new("logs/.gitignore", "logs", "!api/\n")
  let reopened = @sievepath.RuleSet::from_files([root, open], options=opts).unwrap()
  assert_eq(reopened.audit().error_count, 0)
  assert_eq(reopened.is_ignored("logs/api/keep"), Ok(false))
}

///|
test "wildcard audit isolates sibling directories and restores later ignores" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "a/*/\n!a/x/\na/**\n!a/*/keep\n!b/x/\n!b/*/keep\n",
  ).unwrap()
  let errors = rules.audit().findings.filter(f => {
    f.kind == @sievepath.UnreachableNegation
  })
  assert_eq(errors.length(), 1)
  assert_eq(errors[0].source.line, 4)
  assert_eq(errors[0].related_source.unwrap().line, 3)
}

///|
test "audit keeps the last duplicate when an intervening rule changes a decision" {
  for
    (text, earlier_removed, later_removed, ignored) in [
      ("*.log\n!keep.log\n*.log", "!keep.log\n*.log", "*.log\n!keep.log", true),
      (
        "!keep.log\n*.log\n!keep.log", "*.log\n!keep.log", "!keep.log\n*.log", false,
      ),
    ] {
    let rules = @sievepath.RuleSet::from_gitignore(text).unwrap()
    let findings = rules.audit().findings.filter(f => {
      f.kind == @sievepath.DuplicateRule
    })
    assert_eq(findings.length(), 1)
    let issue = findings[0]
    assert_eq(issue.source.line, 3)
    assert_eq(issue.related_source.unwrap().line, 1)
    assert_true(issue.suggestion.contains("keep this later rule"))
    let earlier = @sievepath.RuleSet::from_gitignore(earlier_removed).unwrap()
    let later = @sievepath.RuleSet::from_gitignore(later_removed).unwrap()
    assert_eq(rules.is_ignored("keep.log").unwrap(), ignored)
    assert_eq(earlier.is_ignored("keep.log").unwrap(), ignored)
    assert_eq(later.is_ignored("keep.log").unwrap(), !ignored)
    let impact = @sievepath.compare_rulesets_paths(rules, earlier, [
      "keep.log", "sub/keep.log", "other.log", "main.mbt",
    ])
    assert_true(impact.newly_ignored.is_empty())
    assert_true(impact.newly_included.is_empty())
  }
}
