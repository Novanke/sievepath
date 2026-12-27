///|
fn[T] cli_failure(result : Result[T, String]) -> String {
  match result {
    Err(error) => error
    Ok(_) => abort("expected command preparation to fail")
  }
}

///|
test "empty arguments cannot shift a later positional into an earlier slot" {
  assert_eq(
    cli_failure(parse_filter(["filter", "", "other"])),
    "filter requires a non-empty directory",
  )
  for args in [["", "other", "file"], ["root", "", "file"]] {
    assert_eq(
      cli_failure(prepare_explain(["explain"] + args)),
      "explain requires a non-empty directory and path",
    )
  }
  assert_eq(
    cli_failure(prepare_audit(["audit", "unreadable", "", "--strict"])),
    "audit requires non-empty targets",
  )
}

///|
test "verify rejects conflicting sources and malformed options before policy IO" {
  let base = ["verify", "--policy", "unreadable.json"]
  for
    extra in [
      ["--rules", "a", "--ignore-name", "b"],
      ["--ignore-name", "b", "--rules", "a"],
    ] {
    assert_eq(
      cli_failure(prepare_verify(base + extra)),
      "--rules and --ignore-name are mutually exclusive",
    )
  }
  for name in ["--rules", "--policy", "--ignore-name"] {
    assert_eq(
      cli_failure(prepare_verify(["verify", name, "--json"])),
      "missing value for " + name,
    )
  }
  assert_eq(
    cli_failure(prepare_verify(["verify"])),
    "expected --policy <file.json>",
  )
  assert_eq(
    cli_failure(prepare_verify(base + ["--json", "--json"])),
    "duplicate argument: --json",
  )
  assert_eq(
    cli_failure(prepare_verify(base + ["--policy", "second"])),
    "duplicate argument: --policy",
  )
  assert_eq(
    cli_failure(prepare_verify(base + ["dir", "other"])),
    "unexpected argument: other",
  )
  assert_eq(
    cli_failure(prepare_verify(base + ["--ignore-name", ".git"])),
    "--ignore-name expects a file name",
  )
}

///|
test "verify reads strict JSON, defaults to current directory and preserves policy semantics" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  let policy = dir + "/policy.json"
  write_scoped_diff_fixture(
    dir, "policy.json", "\u{FEFF}{\"required\":[\"LICENSE\"]}",
  )
  let plan = prepare_verify([
    "verify", "--flat", "--policy", policy, "--case-insensitive", "--json",
  ]).unwrap()
  assert_eq(plan.root, ".")
  assert_eq(plan.options, cli_eval_options(true, true))
  assert_true(plan.as_json)
  let rules = @sieve.RuleSet::from_gitignore("", options=plan.options).unwrap()
  assert_false(plan.policy.verify(rules, []).unwrap().summary.passed())
  assert_true(
    plan.policy.verify(rules, [@sieve.PathEntry::new("LICENSE")]).unwrap().summary.passed(),
  )
  write_scoped_diff_fixture(
    dir, "policy.json", "{\"required\":[\"LICENSE\"]}\u{0}",
  )
  assert_eq(
    cli_failure(prepare_verify(["verify", "--policy", policy])),
    policy + ": NUL byte in rule file",
  )
}

///|
test "filter and explain keep legacy overrides while checking reserved names" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, "override", "docs/\n!docs/keep.txt")
  let args = [
    dir,
    "--ignore-name",
    "custom",
    "--rules",
    dir + "/override",
    "--case-insensitive",
    "--flat",
    "--json",
  ]
  let config = parse_filter(["filter", "--show-ignored"] + args).unwrap()
  assert_eq(config.options, cli_eval_options(true, true))
  assert_true(config.show_ignored && config.as_json)
  assert_eq(config.rules_override, dir + "/override")
  let expected = load_single_rule_file(config.rules_override, config.options).unwrap()
  assert_eq(
    prepare_explain(
      ["explain", "--is-dir", "root", "DOCS"] + args[1:].to_owned(),
    ).unwrap(),
    expected.explain_detailed("DOCS", is_dir=true).unwrap().to_json_string(),
  )
  for invalid in ["..", ".", ".git", "a/b"] {
    let flags = ["--ignore-name", invalid]
    let error = "--ignore-name expects a file name, not a path or reserved directory"
    assert_eq(cli_failure(parse_filter(["filter"] + flags)), error)
    assert_eq(cli_failure(prepare_explain(["explain"] + flags)), error)
    assert_eq(cli_failure(prepare_audit(["audit"] + flags)), error)
  }
  assert_eq(
    cli_failure(parse_filter(["filter", "--rules", "--json"])),
    "unknown or incomplete option: --rules",
  )
  assert_eq(
    cli_failure(prepare_audit(["audit", "--ignore-name", "--strict"])),
    "unknown or incomplete option: --ignore-name",
  )
  assert_eq(
    cli_failure(prepare_explain(["explain", dir])),
    "explain requires <dir> <path>",
  )
  assert_eq(
    cli_failure(parse_filter(["filter", "--flat"])),
    "filter requires <dir>",
  )
}

///|
test "nested explain resolves rule provenance and reports late input faults" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".gitignore", "*.log\n")
  write_scoped_diff_fixture(dir, "a/.gitignore", "!keep.log\n")
  let args = ["explain", dir, "a/keep.log"]
  let expected = @sieve.RuleSet::from_files(
      [
        @sieve.RuleFileInput::new(".gitignore", "", "*.log\n"),
        @sieve.RuleFileInput::new("a/.gitignore", "a", "!keep.log\n"),
      ],
      options=cli_eval_options(false, false),
    )
    .unwrap()
    .explain_detailed("a/keep.log")
    .unwrap()
  assert_eq(prepare_explain(args), Ok(expected.to_text()))
  assert_eq(prepare_explain(args + ["--json"]), Ok(expected.to_json_string()))
  assert_true(
    cli_failure(prepare_explain(["explain", dir, "../bad"])).has_prefix(
      "invalid path:",
    ),
  )
  write_scoped_diff_fixture(dir, "z/.gitignore", "#\u{0}")
  assert_true(
    cli_failure(prepare_explain(args)).has_suffix(": NUL byte in rule file"),
  )
  assert_true(
    cli_failure(prepare_audit(["audit", dir])).has_suffix(
      ": NUL byte in rule file",
    ),
  )
  assert_true(
    cli_failure(prepare_explain(args + ["--rules", dir + "/absent"])).has_prefix(
      "failed to read rule file '",
    ),
  )
}

///|
test "independent audit does not combine projects and a late read failure returns no iterator" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, "one", "*.tmp\n")
  write_scoped_diff_fixture(dir, "two", "*.tmp\n")
  let args = [
    "audit",
    dir + "/one",
    dir + "/two",
    "--flat",
    "--case-insensitive",
  ]
  for flags in [[], ["--json"]] {
    let (merged, failed) = prepare_audit(args + flags + ["--strict"]).unwrap()
    let (ordinary, soft) = prepare_audit(args + flags).unwrap()
    assert_true(failed)
    assert_false(soft)
    assert_eq(merged.to_array().join(""), ordinary.to_array().join(""))
    let (independent, hard) = prepare_audit(
      args + flags + ["--independent", "--strict"],
    ).unwrap()
    assert_false(hard)
    assert_true(independent.to_array().join("").contains("one"))
  }
  let missing = dir + "/missing"
  assert_true(
    cli_failure(prepare_audit(args + ["--independent", missing])).has_prefix(
      missing + ": failed to read '",
    ),
  )
  assert_eq(
    cli_failure(prepare_audit(["audit", "--strict"])),
    "audit requires at least one rule file or directory",
  )
}

///|
test "diff retains protection flags, scope and argument errors without opening the tree" {
  let args = ["diff", "--before", "old", "--after", "new", "--dir", "tree"]
  let plain = parse_diff(args).unwrap()
  assert_true(plain.policy is None && plain.scope is None)
  let guarded = parse_diff(
    args +
    [
      "--deny-include", "*.key", "--deny-ignore", "LICENSE", "--flat", "--case-insensitive",
      "--json", "--scope", "src",
    ],
  ).unwrap()
  assert_eq(guarded.scope, Some("src"))
  assert_eq(guarded.options, cli_eval_options(true, true))
  assert_true(guarded.as_json && guarded.policy is Some(_))
  assert_true(
    cli_failure(parse_diff(args + ["--deny-ignore", "!*.txt"])).has_prefix(
      "diff: ",
    ),
  )
  assert_eq(
    cli_failure(parse_diff(args + ["--scope", "--flat"])),
    "unknown or incomplete option: --scope",
  )
  assert_eq(
    cli_failure(parse_diff(["diff"])),
    "diff requires --before <file> --after <file> --dir <dir>",
  )
}
