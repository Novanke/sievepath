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
