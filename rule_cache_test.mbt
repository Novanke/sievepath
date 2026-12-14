///|
fn check_refresh(
  cache : @sievepath.RuleCache,
  files : Array[@sievepath.RuleFileInput],
  options : @sievepath.EvalOptions,
  counts : (Int32, Int32, Int32),
) -> Unit raise {
  let result = cache.refresh(files).unwrap()
  assert_eq(
    (result.compiled_files, result.reused_files, result.removed_files),
    counts,
  )
  let full = @sievepath.RuleSet::from_files(files, options~).unwrap()
  assert_eq(result.rule_count, full.rules.length())
  assert_eq(result.issue_count, full.parse_issues.length())
  assert_eq(cache.snapshot(), full)
  assert_eq(cache.audit().to_json_string(), full.audit().to_json_string())
  let paths = [
    "a/out/", "a/out/keep.log", "a/out/x.log", "b/test.log", "a/图.txt", "a\\out\\x.log",
    "../bad",
  ]
  assert_eq(cache.filter_paths(paths), full.filter_paths(paths))
  for path in paths {
    assert_eq(cache.explain_detailed(path), full.explain_detailed(path))
  }
}

///|
test "refresh matches a fresh compile across edits, renumbering, moves and removal" {
  let root = @sievepath.RuleFileInput::new(".gitignore", "", "*.log\na/out/\n")
  let changed = @sievepath.RuleFileInput::new(
    ".gitignore", "", "# edited\n[bad\n*.tmp\n",
  )
  let a = @sievepath.RuleFileInput::new(
    "rules", "a", "\u{FEFF}!out/keep.log\r\n[bad\r\n图.txt",
  )
  let b = @sievepath.RuleFileInput::new("rules", "b", "!test.log")
  let moved = @sievepath.RuleFileInput::new("rules", "c", b.content)
  for
    options in [
      @sievepath.EvalOptions::default(),
      @sievepath.EvalOptions::new(
        case_sensitive=false,
        prune_ignored_dirs=false,
      ),
      @sievepath.EvalOptions::default().with_posix_paths(),
    ] {
    let cache = @sievepath.RuleCache::new(options~)
    check_refresh(cache, [a, root, b], options, (3, 0, 0))
    let original = cache.snapshot()
    check_refresh(cache, [b, root, a], options, (0, 3, 0))
    check_refresh(cache, [changed, b, a], options, (1, 2, 0))
    check_refresh(cache, [changed, moved, a], options, (1, 2, 1))
    check_refresh(cache, [a], options, (0, 1, 2))
    check_refresh(cache, [], options, (0, 0, 1))
    check_refresh(cache, [root, a, b], options, (3, 0, 0))
    assert_eq(cache.snapshot(), original)
  }
}

///|
test "repeated labels preserve occurrence, scope normalization and precedence" {
  let cache = @sievepath.RuleCache::new()
  let options = @sievepath.EvalOptions::default()
  let a = @sievepath.RuleFileInput::new("rules", "a", "*.log")
  let b = @sievepath.RuleFileInput::new("rules", "./a/", "!*.log")
  let other = @sievepath.RuleFileInput::new("other", "a", "*.log")
  check_refresh(cache, [a, b, other], options, (3, 0, 0))
  check_refresh(cache, [other, a, b], options, (0, 3, 0))
  check_refresh(cache, [b, a], options, (2, 0, 1))
  check_refresh(
    cache,
    [@sievepath.RuleFileInput::new(b.file, "a", b.content)],
    options,
    (0, 1, 1),
  )
}

///|
test "invalid scope preserves last good generation and first error order" {
  let cache = @sievepath.RuleCache::new()
  let ok = @sievepath.RuleFileInput::new("rules", "", "out/")
  let invalid = [
    ok,
    @sievepath.RuleFileInput::new(ok.file, "../bad", ok.content),
    @sievepath.RuleFileInput::new(ok.file, "\u{0000}", ok.content),
  ]
  ignore(cache.refresh([ok]).unwrap())
  let before = cache.snapshot()
  assert_eq(
    cache.refresh(invalid).map(_ => ()),
    @sievepath.RuleSet::from_files(invalid).map(_ => ()),
  )
  assert_eq(cache.snapshot(), before)
  assert_eq(cache.refresh([ok]).unwrap().reused_files, 1)
}

///|
test "mutating snapshot and blocked negations cannot poison cached arrays" {
  let cache = @sievepath.RuleCache::new()
  let files = [
    @sievepath.RuleFileInput::new("rules", "a", "out/\n!out/[ab].log\n[bad\n"),
  ]
  let expected = @sievepath.RuleSet::from_files(files).unwrap()
  ignore(cache.refresh(files).unwrap())
  let copy = cache.snapshot()
  let detail = cache.explain_detailed("a/out/a.log").unwrap()
  guard detail.blocked_negations[0].segments[1] is @sievepath.Segment(atoms) else {
    abort("segment")
  }
  guard atoms[0] is @sievepath.CharClass(_, items) else { abort("class") }
  items.clear()
  atoms.clear()
  detail.blocked_negations[0].scope_segments.clear()
  copy.rules[1].segments.clear()
  copy.parse_issues.clear()
  copy.rules.clear()
  assert_eq(cache.snapshot(), expected)
  assert_eq(cache.refresh(files).unwrap().reused_files, 1)
  assert_eq(cache.snapshot(), expected)
}

///|
test "repeated edits preserve scope order and byte-for-byte detailed reports" {
  let files = Array::makei(32, i => {
    @sievepath.RuleFileInput::new(
      "pkg\{i}/.gitignore",
      "pkg\{i}",
      "cache/\n!cache/keep.log\n[bad\n",
    )
  })
  let cache = @sievepath.RuleCache::new()
  ignore(cache.refresh(files).unwrap())
  for i in 0..<40 {
    let index = i * 7 % 31
    let old = files[index]
    files[index] = @sievepath.RuleFileInput::new(
      old.file,
      old.scope_dir,
      if i % 2 == 0 {
        "# edit \{i}\n*.txt"
      } else {
        "!*.log\n*.log\n*.tmp\n# \{i}"
      },
    )
    let stats = cache.refresh(files).unwrap()
    assert_eq((stats.reused_files, stats.compiled_files), (31, 1))
    let fresh = @sievepath.RuleSet::from_files(files).unwrap()
    let path = "pkg31/cache/keep.log"
    assert_eq(
      cache.explain_detailed(path).unwrap().to_json_string(),
      fresh.explain_detailed(path).unwrap().to_json_string(),
    )
    assert_eq(cache.audit().to_json_string(), fresh.audit().to_json_string())
  }
}
