///|
/// Regression cases reduced from the seeded Git oracle. Literal class
/// members compare to folded bytes; range endpoints keep range semantics.
test "Git ignoreCase distinguishes singletons, ranges and ordinary text" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  for
    (pattern, matches) in [
      ("[A]", false),
      ("[!A]", true),
      ("[a]", true),
      ("[Ab]", false),
      ("[aB]", true),
      ("[\\A]", false),
      ("[A-Z]", true),
      ("[A-A]", true),
      ("[[:upper:]]", true),
      ("[[:lower:]]", true),
      ("A", true),
      ("\\A", false),
      ("\\a", true),
      ("[A[:digit:]]", false),
    ] {
    let rules = @sievepath.RuleSet::from_gitignore(pattern + ".txt", options~).unwrap()
    for file in ["a.txt", "sub/A.TXT"] {
      assert_eq(rules.is_ignored(file), Ok(matches))
    }
  }
}

///|
test "Git case-sensitive mode, generic Glob, flat rules and policy patterns keep their semantics" {
  let flat = @sievepath.EvalOptions::new(
    case_sensitive=false,
    prune_ignored_dirs=false,
  )
  for glob in ["[A].txt", "\\A.txt"] {
    let exact = @sievepath.RuleSet::from_gitignore(glob).unwrap()
    assert_eq(exact.is_ignored("A.txt"), Ok(true))
    assert_eq(exact.is_ignored("a.txt"), Ok(false))
    assert_eq(
      @sievepath.glob_match(glob, "a.txt", case_sensitive=false),
      Ok(true),
    )
    let rules = @sievepath.RuleSet::from_gitignore(glob, options=flat).unwrap()
    assert_eq(rules.is_ignored("a.txt"), Ok(true))
    let git = @sievepath.RuleSet::from_gitignore(
      glob,
      options=@sievepath.EvalOptions::new(case_sensitive=false),
    ).unwrap()
    let policy = @sievepath.ManifestPolicy::new(forbidden=[glob]).unwrap()
    let report = policy
      .verify(git, [@sievepath.PathEntry::new("a.txt")])
      .unwrap()
    assert_eq(report.summary.forbidden_count, 1)
  }
}

///|
test "scoped exceptions keep rule IDs across cached, full and single-file queries" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  let root = @sievepath.RuleFileInput::new(
    ".gitignore", "", "*.log\n[A]/\n\\A/\n",
  )
  let sub = @sievepath.RuleFileInput::new(
    "a/.gitignore", "a", "![A].log\n![a].log\n",
  )
  let files = [root, sub]
  let cache = @sievepath.RuleCache::new(options~)
  ignore(cache.refresh(files).unwrap())
  assert_eq(cache.refresh(files).unwrap().reused_files, 2)
  let detail = @sievepath.explain_from_files(files, "a/A.log", options~).unwrap()
  assert_eq(detail.decision.verdict, @sievepath.Included)
  assert_eq(detail.decision.trace.map(step => step.rule_id), [1, 5])
  assert_eq(cache.explain_detailed("a/A.log").unwrap(), detail)
  assert_eq(cache.snapshot().explain_detailed("a/A.log").unwrap(), detail)
}

///|
test "audit uses the same Git case semantics for shadows, duplicates and directory coverage" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  for
    content in ["[a].txt\n![A].txt", "A.txt\n\\A.txt", "\\A/*/\n!a/*/keep.txt"] {
    let rules = @sievepath.RuleSet::from_gitignore(content, options~).unwrap()
    for finding in rules.audit().findings {
      assert_false(finding.kind == @sievepath.DuplicateRule)
      assert_false(finding.kind == @sievepath.ShadowedRule)
      assert_false(finding.kind == @sievepath.UnreachableNegation)
    }
  }
  let flat = @sievepath.EvalOptions::new(
    case_sensitive=false,
    prune_ignored_dirs=false,
  )
  let rules = @sievepath.RuleSet::from_gitignore(
    "[a].txt\n![A].txt",
    options=flat,
  ).unwrap()
  assert_true(
    rules.audit().findings.any(f => f.kind == @sievepath.ShadowedRule),
  )
}

///|
test "literal uppercase escape differs from escaped backslash plus normal letter" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false).with_posix_paths()
  let rules = @sievepath.RuleSet::from_gitignore(
    "src/\\A*.txt\nsrc/\\\\A*.txt\nsrc/[\\Ab].log",
    options~,
  ).unwrap()
  assert_eq(rules.is_ignored("src/abc.txt"), Ok(false))
  assert_eq(rules.is_ignored("src/\\abc.txt"), Ok(true))
  assert_eq(rules.is_ignored("src/b.log"), Ok(true))
  assert_eq(rules.is_ignored("src/A.log"), Ok(false))
}
