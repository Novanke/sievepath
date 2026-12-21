///|
test "strict contents reserves a descendant only for required trailing globstars" {
  let rules = @sievepath.RuleSet::from_gitignore("*.tmp\n").unwrap()
  let original = @sievepath.ManifestPolicy::new(
    required=["dist/**", "dist/**/**", "**/dist/**", "**"],
    forbidden=["dist/**"],
  ).unwrap()
  let strict = original.with_strict_contents()
  let expected = ["dist/**", "dist/**/**", "**/dist/**"]
  let same_name = files(["dist"])
  let result = strict.verify(rules, same_name).unwrap()
  assert_eq(result.summary.missing, expected)
  assert_eq(result.summary.forbidden_count, 1)
  let legacy = original.verify(rules, same_name).unwrap()
  assert_eq(legacy.summary.missing, [])
  assert_eq(result.forbidden, legacy.forbidden)
  assert_eq(
    strict.verify(rules, files(["x/dist"])).unwrap().summary.missing,
    expected,
  )
  assert_eq(
    strict.verify(rules, files(["x/dist/a"])).unwrap().summary.missing,
    ["dist/**", "dist/**/**"],
  )
  let dir = @sievepath.PathEntry::new("dist", is_dir=true)
  assert_eq(
    strict.verify(rules, [dir]).unwrap().summary.missing,
    expected + ["**"],
  )
  let ignored = strict.verify(rules, [dir] + files(["dist/a.tmp"])).unwrap()
  assert_eq(ignored.summary.missing, expected + ["**"])
  for path in ["dist/a", "dist/lib/a"] {
    assert_eq(strict.verify(rules, files([path])).unwrap().summary.missing, [])
  }
}

///|
test "strict contents preserves generic Unicode prefixes and interior zero-depth matches" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "",
    options=@sievepath.EvalOptions::new(case_sensitive=false),
  ).unwrap()
  let policy = @sievepath.ManifestPolicy::new(required=[
      "?/DIR/**", "包/**/dir/file", "/**",
    ])
    .unwrap()
    .with_strict_contents()
  assert_true(
    policy.verify(rules, files(["包/dir/file"])).unwrap().summary.passed(),
  )
  assert_eq(policy.verify(rules, files(["包/dir"])).unwrap().summary.missing, [
    "?/DIR/**", "包/**/dir/file",
  ])
}

///|
test "missing evidence agrees with rule decisions, retains order and avoids guessing" {
  let rules = @sievepath.RuleSet::from_files([
    @sievepath.RuleFileInput::new(".gitignore", "", "# root\nout/\n!out/a"),
    @sievepath.RuleFileInput::new("pkg/.gitignore", "pkg", "# sub\n*.tmp"),
  ]).unwrap()
  let required = [
    "/LICENSE", "./gone", "pkg/x.tmp", "out/a", "*.js", "LICENSE", "/pkg/x.tmp",
    "out/missing",
  ]
  let policy = @sievepath.ManifestPolicy::new(required~).unwrap()
  let entries = [@sievepath.PathEntry::new("LICENSE", is_dir=true)] +
    files(["pkg/x.tmp", "out/a"])
  let result = policy.verify_explained(rules, entries).unwrap()
  assert_eq(result.report, policy.verify(rules, entries).unwrap())
  let items = result.missing_details
  assert_eq(items.map(item => item.pattern), required)
  assert_eq(items[0].reason, IsDirectory)
  assert_eq(items[1].reason, NotFound)
  assert_eq(items[1].path, Some("gone"))
  assert_eq(
    items[2].reason,
    Ignored(rules.explain_detailed("pkg/x.tmp").unwrap().decision.reason),
  )
  assert_eq(
    items[3].reason,
    Ignored(rules.explain_detailed("out/a").unwrap().decision.reason),
  )
  assert_eq(items[4].reason, NoIncludedMatch)
  assert_eq(items[4].path, None)
  assert_eq(items[5].reason, NoIncludedMatch)
  assert_eq(items[6].reason, items[2].reason)
  assert_eq(items[7].reason, NotFound)
  assert_true(
    result.to_text().contains("parent=\"out\" via \".gitignore\":2 \"out/\""),
  )
  assert_true(
    result
    .to_json_string()
    .contains("\"file\":\"pkg/.gitignore\",\"scope_dir\":\"pkg\",\"line\":2"),
  )
}

///|
test "explained batches retain only final misses and preserve streamed forbidden records" {
  let policy = @sievepath.ManifestPolicy::new(
    required=["/A", "/b", "/OK", "/GONE", "/gone"],
    forbidden=["*.key"],
  ).unwrap()
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  let rules = @sievepath.RuleSet::from_gitignore("a\nb", options~).unwrap()
  let first = [@sievepath.PathEntry::new("A", is_dir=true)] +
    files(["b", "one.key"])
  let last = [@sievepath.PathEntry::new("B", is_dir=true)] +
    files(["a", "ok", "two.key"])
  let whole = policy.verify_explained(rules, first + last).unwrap()
  assert_eq(whole.missing_details.map(d => d.path), [
    Some("a"),
    Some("b"),
    Some("GONE"),
    Some("gone"),
  ])
  let hits = []
  let result = policy
    .check_batches(
      rules,
      [first, [], last].iter(),
      hit => hits.push(hit),
      explain=true,
    )
    .unwrap()
  assert_eq(result.missing_details, Some(whole.missing_details))
  assert_eq(result.summary, whole.report.summary)
  let records = hits.map(hit => hit.to_json_string()).join(",")
  assert_eq(
    result.json_chunks([records].iter()).to_array().join(""),
    whole.to_json_string(),
  )
  assert_eq(
    result.to_text() + "\n" + hits.map(hit => hit.to_text()).join("\n"),
    whole.to_text(),
  )
  assert_true(
    policy.check_batches(
      rules,
      [first, files(["../bad"])].iter(),
      _ => (),
      explain=true,
    )
    is Err(_),
  )
  assert_true(
    policy.check_batches(rules, [first].iter(), _ => ()).unwrap().missing_details
    is None,
  )
}

///|
test "escaped literals and control characters use the scanned spelling, safely quoted" {
  let rules = @sievepath.RuleSet::from_gitignore("*", file="line\nbreak").unwrap()
  let policy = @sievepath.ManifestPolicy::new(required=["/x\\*y"]).unwrap()
  let result = policy.verify_explained(rules, files(["x*y"])).unwrap()
  assert_eq(result.missing_details[0].path, Some("x*y"))
  assert_true(result.to_text().contains("line\\nbreak"))
  assert_false(result.to_json_string().contains("\n"))
}
