///|
/// Run even the POSIX-only names on Windows in memory. The filesystem runner
/// separately skips names a platform cannot create and asks Git for a verdict.
test "fixed Git corpus agrees across batch, direct and single-path SDK evaluation" {
  let mut count = 0
  for c in fixtures() {
    let inputs = []
    for path, content in c.rules {
      let scope = if path == ".gitignore" {
        ""
      } else {
        path.strip_suffix("/.gitignore").unwrap().to_owned()
      }
      inputs.push(@sieve.RuleFileInput::new(path, scope, content))
    }
    let opts = @sieve.EvalOptions::new(case_sensitive=!c.fold)
    let options = if c.posix { opts.with_posix_paths() } else { opts }
    let rules = @sieve.RuleSet::from_files(inputs, options~).unwrap()
    let batch = rules.filter_paths(c.files)
    assert_true(batch.invalid_paths.is_empty())
    assert_eq(
      batch.ignored.length() + batch.included.length(),
      c.files.length(),
    )
    assert_eq((c.name, batch.included.map(d => d.path)), (c.name, c.kept))
    for file in c.files {
      let expected = !c.kept.contains(file)
      let reason = rules.explain_detailed(file).unwrap()
      assert_eq(
        (c.name, file, rules.is_ignored(file).unwrap()),
        (c.name, file, expected),
      )
      assert_eq(reason.decision.verdict == @sieve.Ignored, expected)
      assert_eq(
        @sieve.explain_from_files(inputs, file, options~).unwrap(),
        reason,
      )
      count += 1
    }
  }
  assert_eq(count, 134)
}
