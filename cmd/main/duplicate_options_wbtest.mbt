///|
test "diff rejects repeated snapshot, directory and scope even when values coincide" {
  let args = [
    "diff", "--before", "old", "--after", "new", "--dir", "root", "--scope", ".",
    "--json", "--deny-include", "*.key",
  ]
  for
    (option, value) in [
      ("--before", "old"),
      ("--after", "new"),
      ("--dir", "root"),
      ("--scope", "."),
    ] {
    for replacement in [value, "different"] {
      assert_eq(
        cli_failure(parse_diff(args + [option, replacement])),
        "duplicate argument: " + option,
      )
    }
  }
}

///|
test "duplicate rule inputs fail before filesystem access including explicit defaults" {
  for
    (option, value) in [("--ignore-name", ".gitignore"), ("--rules", "missing")] {
    for replacement in [value, "override"] {
      let flags = [option, value, "--flat", "--json", option, replacement]
      let expected = "duplicate argument: " + option
      assert_eq(
        cli_failure(parse_filter(["filter", "absent"] + flags)),
        expected,
      )
      assert_eq(
        cli_failure(prepare_explain(["explain", "absent", "file"] + flags)),
        expected,
      )
      if option == "--ignore-name" {
        assert_eq(
          cli_failure(prepare_audit(["audit", "--strict", "absent"] + flags)),
          expected,
        )
      }
      assert_eq(
        cli_failure(
          prepare_verify(["verify", "--policy", "missing.json"] + flags),
        ),
        expected,
      )
    }
  }
  assert_eq(
    cli_failure(
      parse_filter(["filter", ".", "--rules", "--json", "--rules", "file"]),
    ),
    "unknown or incomplete option: --rules",
  )
}

///|
test "option values may coincide and repeatable guards and switches stay legal" {
  let plan = parse_diff([
    "diff", "--before", "same", "--after", "same", "--dir", ".", "--scope", ".",
    "--deny-include", "*.key", "--json", "--deny-ignore", "*.key", "--deny-ignore",
    "*.key", "--deny-include", "*.key", "--json",
  ]).unwrap()
  assert_true(plan.policy is Some(_) && plan.as_json)
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, "one", "*.tmp\n")
  let file = dir + "/one"
  let (_, failed) = prepare_audit(["audit", file, "--strict", file, "--strict"]).unwrap()
  assert_true(failed)
}
