///|
test "explain records full override chain and effective rule" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "*.log\n!important.log\n*.log\n",
  ).unwrap()

  let d = rules.explain("logs/important.log").unwrap()
  assert_eq(d.verdict, @sievepath.Ignored)
  assert_eq(d.trace.length(), 3)
  assert_true(d.trace[0].superseded)
  assert_true(d.trace[1].superseded)
  assert_false(d.trace[2].superseded)
  assert_eq(d.effective_rule().unwrap().line, 3)

  let default_d = rules.explain("src/app.mbt").unwrap()
  assert_eq(default_d.verdict, @sievepath.Included)
  assert_eq(default_d.reason, @sievepath.DefaultIncluded)
  assert_eq(default_d.effective_rule(), None)
}

///|
test "explain_detailed surfaces negations blocked by ignored parent directories" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "build/\n!build/release/keep.wasm\n",
  ).unwrap()

  let detail = rules.explain_detailed("build/release/keep.wasm").unwrap()
  assert_eq(detail.decision.verdict, @sievepath.Ignored)
  match detail.decision.reason {
    @sievepath.BlockedByIgnoredParent(parent, _, src) => {
      assert_eq(parent, "build")
      assert_eq(src.line, 1)
    }
    _ => fail("expected BlockedByIgnoredParent reason")
  }
  assert_eq(detail.blocked_negations.length(), 1)
  assert_eq(detail.blocked_negations[0].source.line, 2)
}

///|
test "scoped explanation counts valid sibling rules in global order" {
  let files = [
    @sievepath.RuleFileInput::new("a/deep/rules", "a/deep", "*.log\n"),
    @sievepath.RuleFileInput::new(
      "a/rules",
      "a",
      "\u{FEFF}# comment\r\n \t\r\n*.tmp\r\n[[:unknown:]]\r\n" +
      "[z-a]\r\n[é-ê].txt\r\n!\r\n\\#literal\r\nbad\\\r\n",
    ),
    @sievepath.RuleFileInput::new("z/first", "z", "!keep.log\n"),
    @sievepath.RuleFileInput::new("b/rules", "b", "[[:digit:]].tmp\n"),
    @sievepath.RuleFileInput::new("root/rules", "", "*.log\n"),
    @sievepath.RuleFileInput::new("z/last", "z", "keep.log\n"),
    @sievepath.RuleFileInput::new("late/rules", "late", "*.bak\n"),
  ]
  let target = "z/keep.log"
  let full = @sievepath.RuleSet::from_files(files)
    .unwrap()
    .explain_detailed(target)
    .unwrap()
  let scoped = @sievepath.explain_from_files(files, target).unwrap()
  assert_eq(scoped, full)
  assert_eq(scoped.to_json_string(), full.to_json_string())
  assert_eq(scoped.decision.trace.map(step => step.rule_id), [1, 6, 8])
  assert_eq(scoped.decision.effective_rule().unwrap().file, "z/last")
}

///|
test "scoped explanation preserves strict POSIX scopes in Git and flat modes" {
  let files = [
    @sievepath.RuleFileInput::new("root", "", "pack\\\\set/\n"),
    @sievepath.RuleFileInput::new("unrelated", "pack", "*.txt\n"),
    @sievepath.RuleFileInput::new("literal", "pack\\set", "!KEEP.txt\n"),
    @sievepath.RuleFileInput::new("deeper", "pack\\set/keep.txt", "!keep.txt\n"),
  ]
  let target = "PACK\\SET/keep.txt"
  for prune in [true, false] {
    let options = @sievepath.EvalOptions::new(
      prune_ignored_dirs=prune,
      case_sensitive=false,
    ).with_posix_paths()
    let rules = @sievepath.RuleSet::from_files(files, options~).unwrap()
    let scoped = @sievepath.explain_from_files(files, target, options~).unwrap()
    assert_eq(scoped, rules.explain_detailed(target).unwrap())
    if prune {
      assert_eq(scoped.decision.trace.map(step => step.rule_id), [1])
      assert_eq(scoped.blocked_negations.map(rule => rule.id), [3])
    } else {
      assert_eq(scoped.decision.trace.map(step => step.rule_id), [1, 3])
      assert_eq(scoped.decision.verdict, @sievepath.Included)
    }
    let scope = "PACK\\SET"
    let directory = @sievepath.explain_from_files(
      files,
      scope,
      is_dir=true,
      options~,
    ).unwrap()
    assert_eq(directory, rules.explain_detailed(scope, is_dir=true).unwrap())
    assert_eq(directory.decision.trace.map(step => step.rule_id), [1])
  }
}

///|
test "scoped explanation validates every scope before the target" {
  let invalid = [
    @sievepath.RuleFileInput::new("root", "", "*.log\n"),
    @sievepath.RuleFileInput::new("bad", "../outside", "# no active rules\n"),
  ]
  match @sievepath.explain_from_files(invalid, "../target") {
    Err(@sievepath.InvalidScope(@sievepath.ParentEscape(path))) =>
      assert_eq(path, "../outside")
    _ => fail("scope error must precede target error")
  }
  match @sievepath.explain_from_files([invalid[0]], "../target") {
    Err(@sievepath.InvalidTarget(@sievepath.ParentEscape(path))) =>
      assert_eq(path, "../target")
    _ => fail("expected an invalid target error")
  }
}

///|
test "filter_paths separates included, ignored, and invalid entries" {
  let rules = @sievepath.RuleSet::from_gitignore("*.tmp\ndist/\n!keep.tmp\n").unwrap()

  let report = rules.filter_paths([
    "src/lib.mbt", "a.tmp", "keep.tmp", "dist/bundle.js", "../escape.txt",
  ])
  assert_eq(report.included.length(), 2)
  assert_eq(report.included[0].path, "src/lib.mbt")
  assert_eq(report.included[1].path, "keep.tmp")
  assert_eq(report.ignored.length(), 2)
  assert_eq(report.ignored[0].path, "a.tmp")
  assert_eq(report.ignored[1].path, "dist/bundle.js")
  assert_eq(report.invalid_paths.length(), 1)
  assert_eq(report.invalid_paths[0].0, "../escape.txt")
}
