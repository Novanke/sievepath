///|
test "scan batches round-trip paths with embedded LF and split UTF-8" {
  let batches = []
  let paths : Array[@sieve.PathEntry] = []
  for i in 0..<1025 {
    let name = "dir\n" + "x".repeat(120) + "🦊-" + i.to_string()
    paths.push(@sieve.PathEntry::new(name, is_dir=i % 2 == 0))
  }
  let received = []
  let code = with_report_spool("filter", spool => {
    for entry in paths {
      spool.append_scan_entry([if entry.is_dir { "D" } else { "F" }, entry.path])
    }
    for _ in 0..<4 {
      let entries = spool.read_entries()
      batches.push(entries.length())
      received.append(entries)
    }
    0
  })
  assert_eq(code, 0)
  assert_eq(batches, [512, 512, 1, 0])
  assert_eq(received, paths)
}

///|
test "disk and memory sections preserve commas across empty batches and risk envelopes" {
  let records = ["\"first\"", "\"" + "x".repeat(65526) + "🦊\"", "\"last\""]
  let mut json = ""
  let mut text = ""
  let mut count = 0
  let code = with_report_spool("diff", spool => {
    count = append_json_records(spool, 3, records[:2].to_owned().iter(), count)
    count = append_json_records(spool, 3, Iter::empty(), count)
    count = append_json_records(spool, 3, Iter::singleton(records[2]), count)
    spool.append(1, "[]")
    json = guarded_chunks(count, spool.chunks(3), spool.chunks(1), true)
      .to_array()
      .join("")
    text = guarded_chunks(
        0,
        spool.chunks(2),
        Iter::singleton("unchanged"),
        false,
      )
      .to_array()
      .join("")
    0
  })
  assert_eq(code, 0)
  assert_eq(count, 3)
  assert_eq(
    json,
    "{\"risk_count\":3,\"risks\":[" + records.join(",") + "],\"impact\":[]}",
  )
  assert_eq(text, "Protected changes: 0\nunchanged")
}

///|
test "scan priority and override read failures retain the original source" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  write_scoped_diff_fixture(dir, ".gitignore", "#\u{0}")
  write_scoped_diff_fixture(dir, "override", "*.txt")
  write_scoped_diff_fixture(dir, "example.txt", "")
  let options = cli_eval_options(false, false)
  let mut message = ""
  let mut ignored = false
  let code = with_report_spool("filter", spool => {
    let missing = dir + "/missing"
    let error = cli_failure(
      scan_filter_rules(spool, missing, ".gitignore", "also-missing", options),
    )
    if !error.contains("missing") || error.contains("also-missing") {
      return 1
    }
    let program = scan_filter_rules(
      spool,
      dir,
      ".gitignore",
      dir + "/override",
      options,
    ).unwrap()
    ignored = program.is_ignored("example.txt").unwrap()
    message = cli_failure(load_single_rule_file(dir + "/.gitignore", options))
    0
  })
  assert_eq(code, 0)
  assert_true(ignored)
  assert_eq(
    message,
    "failed to read rule file '" + dir + "/.gitignore': NUL byte in rule file",
  )
}
