///|
test "rule discovery checks literal names against the scanning platform" {
  for windows in [true, false] {
    for name in ["", ".", "..", ".git", "a/b", "a\u{0}b"] {
      assert_false(valid_ignore_name(name, windows~))
    }
    for
      name in [
        ".gitignore", ".GITIGNORE", ".gitignore.local", "rules [1]", "规则",
      ] {
      assert_true(valid_ignore_name(name, windows~))
    }
  }
  for
    name in [
      "a\\b", "C:.gitignore", "*.ignore", "a?b", "a\"b", "<a", "b>", "a|b", "a\tb",
    ] {
    assert_false(valid_ignore_name(name, windows=true))
    assert_true(valid_ignore_name(name, windows=false))
  }
}

///|
test "Git metadata detection reserves complete names only" {
  for windows in [true, false] {
    assert_true(is_git_metadata(".git", windows~))
    for name in [".Git", ".GIT", ".gIt"] {
      assert_eq(is_git_metadata(name, windows~), windows)
    }
    for name in [".gitignore", ".GITHUB", ".gitmodules", "git", "app.git"] {
      assert_false(is_git_metadata(name, windows~))
    }
    let discover = rule_name_predicate(".gitignore", windows~)
    assert_true(discover(".gitignore"))
    assert_eq(discover(".GitIgnore"), windows)
    assert_false(discover(".gitignore.bak"))
    assert_false(rule_name_predicate("custom", windows~)("CUSTOM"))
    assert_false(rule_name_predicate("", windows~)(".gitignore"))
  }
  assert_eq(valid_ignore_name(".GiT"), !host_uses_windows_paths())
}

///|
test "audit and explain agree on rule spelling, scope, IDs and metadata traversal" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".GITIGNORE", "# root\n*.log\n")
  write_scoped_diff_fixture(dir, "pkg/.GitIgnore", "!keep.log\n")
  write_scoped_diff_fixture(dir, ".GIT/.gitignore", "[\n")
  write_scoped_diff_fixture(dir, ".github/.gitignore", "notes\n")
  let windows = host_uses_windows_paths()
  let aliases = windows && read_text_file(dir + "/.gitignore") is Ok(_)
  let names = scan_directory_rule_files(
      dir,
      ".gitignore",
      cli_eval_options(false, false),
    )
    .unwrap()
    .map(file => file.0.file)
  if aliases {
    assert_eq(names, [".GITIGNORE", ".github/.gitignore", "pkg/.GitIgnore"])
  } else if windows {
    assert_eq(names, [".github/.gitignore"])
  } else {
    assert_eq(names, [".GIT/.gitignore", ".github/.gitignore"])
  }
  for fold in [true, false] {
    let options = cli_eval_options(false, fold)
    let report = audit_targets([dir], ".gitignore", options).unwrap()
    assert_eq(report.rule_count, if aliases { 3 } else { 1 })
    assert_eq(report.error_count, if windows { 0 } else { 1 })
    let detail = explain_directory(
      dir,
      ".gitignore",
      "pkg/keep.log",
      is_dir=false,
      options~,
    ).unwrap()
    let files = scan_directory_rule_files(dir, ".gitignore", options).unwrap()
    let full = @sieve.RuleSet::compose_shared(files, options~).unwrap()
    assert_eq(detail, full.explain_detailed("pkg/keep.log").unwrap())
    if aliases {
      let trace = detail.decision.trace
      assert_eq(trace.map(step => step.rule_id), [1, 3])
      assert_eq(trace[0].source.file, ".GITIGNORE")
      assert_eq(trace[0].source.line, 2)
      assert_eq(trace[1].source.file, "pkg/.GitIgnore")
      assert_eq(trace[1].source.scope_dir, "pkg")
    } else {
      assert_true(detail.decision.trace.is_empty())
    }
  }
}

///|
test "scoped snapshots replace the discovered alias but retain other scopes" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".GitIgnore", "*.log\n")
  write_scoped_diff_fixture(dir, "pkg/.GITIGNORE", "!keep.log\n")
  write_scoped_diff_fixture(dir, "pkg/keep.log", "")
  write_scoped_diff_fixture(dir, "pkg/drop.log", "")
  let aliases = host_uses_windows_paths() &&
    read_text_file(dir + "/.gitignore") is Ok(_)
  for fold in [false, true] {
    let report = compare_scoped_directory(
      dir,
      "pkg",
      "",
      "!keep.log\n",
      cli_eval_options(false, fold),
    ).unwrap()
    assert_true(report.newly_ignored.is_empty())
    if aliases {
      assert_eq(report.newly_included.map(change => change.path), [
        "pkg/keep.log",
      ])
      let restored = report.newly_included[0]
      assert_eq(restored.before.effective_rule().unwrap().file, ".GitIgnore")
      assert_eq(restored.after.effective_rule().unwrap().file, "pkg/.gitignore")
    } else {
      assert_true(report.newly_included.is_empty())
    }
  }
}

///|
test "exact spellings win in directories with distinct names and custom names remain literal" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".gitignore", "*.log\n")
  write_scoped_diff_fixture(dir, ".CUSTOM", "*.tmp\n")
  let options = cli_eval_options(false, true)
  let exact = scan_directory_rule_files(dir, ".CUSTOM", options).unwrap()
  assert_eq(exact.map(pair => pair.0.file), [".CUSTOM"])
  assert_true(
    scan_directory_rule_files(dir, ".custom", options).unwrap().is_empty(),
  )
  if read_text_file(dir + "/.GITIGNORE") is Err(_) {
    write_scoped_diff_fixture(dir, ".GITIGNORE", "*.key\n")
    for (requested, rule) in [(".gitignore", "*.log"), (".GITIGNORE", "*.key")] {
      let files = scan_directory_rule_files(dir, requested, options).unwrap()
      assert_eq(files.map(pair => pair.0.file), [requested])
      assert_eq(files[0].1.rules[0].source.raw_line, rule)
    }
  }
}

///|
test "an explicit rules file bypasses discovery without admitting Git metadata" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".GITIGNORE", "#\u{0}\n")
  write_scoped_diff_fixture(dir, ".GiT", "gitdir: example\n")
  write_scoped_diff_fixture(dir, "rules", "*.key\n")
  write_scoped_diff_fixture(dir, "a.key", "")
  let options = cli_eval_options(false, false)
  let mut entries = []
  let status = with_report_spool("filter", spool => {
    let rules = scan_filter_rules(
      spool,
      dir,
      ".gitignore",
      dir + "/rules",
      options,
    ).unwrap()
    entries = spool.read_entries().map(entry => entry.path)
    if rules.is_ignored("a.key") == Ok(true) {
      0
    } else {
      1
    }
  })
  assert_eq(status, 0)
  assert_true(entries.contains(".GITIGNORE"))
  assert_eq(entries.contains(".GiT"), !host_uses_windows_paths())
  if host_uses_windows_paths() &&
    read_text_file(dir + "/.gitignore") is Err("NUL byte in rule file") {
    let message = cli_failure(
      scan_directory_rule_files(dir, ".gitignore", options),
    )
    assert_true(message.has_suffix(".GITIGNORE: NUL byte in rule file"))
  }
}
