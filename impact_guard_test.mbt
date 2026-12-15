///|
test "guard checks change direction, preserves evidence and picks first matching glob" {
  let before = @sievepath.RuleSet::from_gitignore(".env\n*.tmp\n").unwrap()
  let after = @sievepath.RuleSet::from_gitignore("LICENSE\nsrc/\n*.tmp\n").unwrap()
  let report = @sievepath.compare_rulesets_paths(before, after, [
    ".env", "web/.env", "LICENSE", "src/lib/main.mbt", "stable.tmp", "README.md",
  ])
  let policy = @sievepath.ImpactGuard::new(
    deny_include=[".env", "**/.env", "README.md"],
    deny_ignore=["/LICENSE", "src/**/*.mbt", "*.tmp"],
  ).unwrap()
  let hits = policy.check(report).unwrap()
  assert_eq(hits.map(h => h.pattern), [
    "/LICENSE", "src/**/*.mbt", ".env", ".env",
  ])
  assert_eq(hits[1].change, report.newly_ignored[1])
  assert_eq(hits[1].change.after.effective_rule().unwrap().line, 2)
  assert_eq(hits[2].change.before.effective_rule().unwrap().line, 1)
  let reverse = @sievepath.compare_rulesets_paths(after, before, [
    ".env", "LICENSE", "src/lib/main.mbt",
  ])
  assert_true(policy.check(reverse).unwrap().is_empty())
}

///|
test "guard distinguishes directory, root anchors, POSIX backslash and case" {
  let options = @sievepath.EvalOptions::default().with_posix_paths()
  let before = @sievepath.RuleSet::from_gitignore("", options~).unwrap()
  let after = @sievepath.RuleSet::from_gitignore("*", options~).unwrap()
  let report = @sievepath.compare_rulesets_paths(before, after, [
    "LICENSE", "sub/LICENSE", "build/", "lib/build", "box\\secret", "box/secret",
    "图.txt",
  ])
  let policy = @sievepath.ImpactGuard::new(
    deny_ignore=["/license", "build/", "box/secret", "?.txt"],
    case_sensitive=false,
  ).unwrap()
  assert_eq(policy.check(report).unwrap().map(r => r.change.path), [
    "LICENSE", "build", "box/secret", "图.txt",
  ])
}

///|
test "guard rejects invalid input instead of reporting a clean diff" {
  assert_true(@sievepath.ImpactGuard::new() is Err(_))
  for bad in ["", "# comment", "!override", "bad[", "x\ny", "x\u{0000}"] {
    assert_true(
      @sievepath.ImpactGuard::new(deny_ignore=["LICENSE", bad]) is Err(_),
    )
  }
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  let policy = @sievepath.ImpactGuard::new(deny_include=["*"]).unwrap()
  let invalid = @sievepath.compare_rulesets_paths(rules, rules, ["../bad"])
  assert_true(policy.check(invalid) is Err(_))
}

///|
test "guard escapes risk fields and leaves ordinary impact JSON unchanged" {
  let before = @sievepath.RuleSet::from_gitignore("*").unwrap()
  let after = @sievepath.RuleSet::from_gitignore("").unwrap()
  let report = @sievepath.compare_rulesets_paths(before, after, ["a\"b\n.txt"])
  let json = report.to_json_string()
  let policy = @sievepath.ImpactGuard::new(deny_include=["a\"*"]).unwrap()
  let risk = policy.check(report).unwrap()[0]
  assert_eq(
    risk.to_json_string(),
    "{\"kind\":\"newly_included\",\"path\":\"a\\\"b\\n.txt\",\"is_dir\":false,\"pattern\":\"a\\\"*\"}",
  )
  assert_false(risk.to_text().contains("\n"))
  assert_eq(report.to_json_string(), json)
}

///|
test "dot prefix anchors protection globs and retains original evidence" {
  let before = @sievepath.RuleSet::from_gitignore(".env").unwrap()
  let after = @sievepath.RuleSet::from_gitignore("LICENSE").unwrap()
  let report = @sievepath.compare_rulesets_paths(before, after, [
    "LICENSE", "sub/LICENSE", ".env", "sub/.env",
  ])
  let policy = @sievepath.ImpactGuard::new(deny_ignore=["./LICENSE"], deny_include=[
    "./.env",
  ]).unwrap()
  let risks = policy.check(report).unwrap()
  assert_eq(risks.map(r => (r.change.path, r.pattern)), [
    ("LICENSE", "./LICENSE"),
    (".env", "./.env"),
  ])
  for bad in ["../LICENSE", "src/../LICENSE", "src/./file", ".", "./"] {
    assert_true(@sievepath.ImpactGuard::new(deny_ignore=[bad]) is Err(_))
  }
}
