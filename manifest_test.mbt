///|
fn files(paths : Array[String]) -> Array[@sievepath.PathEntry] {
  paths.map(path => @sievepath.PathEntry::new(path))
}

///|
test "manifest applies to the final snapshot even with no rule changes" {
  let rules = @sievepath.RuleSet::from_gitignore("*.tmp\n").unwrap()
  let paths = [
    "sub/LICENSE", ".env", "dist/app.js", "dist/vendor/app.js", "a.tmp", "lib/a.key",
  ]
  let changes = @sievepath.compare_rulesets_paths(rules, rules, paths)
  assert_true(changes.newly_included.is_empty())
  assert_true(changes.newly_ignored.is_empty())
  let report = @sievepath.ManifestPolicy::new(
      required=["/LICENSE", "dist/**/*.js", "dist/app.js", "a.tmp"],
      forbidden=[".env", "**/.env", "*.key", "*.tmp"],
    )
    .unwrap()
    .verify(rules, files(paths))
    .unwrap()
  assert_false(report.summary.passed())
  assert_eq(report.summary.missing, ["/LICENSE", "a.tmp"])
  assert_eq(report.summary.included_files, 5)
  assert_eq(report.summary.ignored_files, 1)
  assert_eq(report.summary.forbidden_count, 2)
  assert_eq(report.forbidden.map(hit => (hit.path, hit.pattern)), [
    (".env", ".env"),
    ("lib/a.key", "*.key"),
  ])
}

///|
test "manifest inherits directory pruning and scoped exceptions" {
  let policy = @sievepath.ManifestPolicy::new(required=["dist/keep.js"], forbidden=[
    "dist/private.js",
  ]).unwrap()
  let entries = files(["dist/keep.js", "dist/private.js"])
  for (rule, passes) in [("dist/", false), ("dist/*", true)] {
    let rules = @sievepath.RuleSet::from_files([
      @sievepath.RuleFileInput::new(".gitignore", "", rule),
      @sievepath.RuleFileInput::new("dist/.gitignore", "dist", "!keep.js"),
    ]).unwrap()
    let result = policy.verify(rules, entries).unwrap()
    assert_eq(result.summary.passed(), passes)
    assert_eq(result.forbidden.length(), 0)
  }
}

///|
test "directory names do not satisfy file requirements or trigger bans" {
  let policy = @sievepath.ManifestPolicy::new(required=["/LICENSE"], forbidden=[
    ".env",
  ]).unwrap()
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  let dirs = [
    @sievepath.PathEntry::new("LICENSE", is_dir=true),
    @sievepath.PathEntry::new(".env", is_dir=true),
  ]
  let empty = policy.verify(rules, []).unwrap()
  assert_eq(policy.verify(rules, dirs).unwrap(), empty)
  assert_eq(
    empty.to_text(),
    "FAIL included=0 ignored=0 missing=1 forbidden=0\n[missing] \"/LICENSE\"",
  )
  assert_true(
    @sievepath.ManifestPolicy::new(forbidden=["*"])
    .unwrap()
    .verify(rules, [])
    .unwrap().summary.passed(),
  )
}

///|
test "case options, normalized inputs, basename and literal POSIX backslashes" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false).with_posix_paths()
  let rules = @sievepath.RuleSet::from_gitignore("", options~).unwrap()
  let report = @sievepath.ManifestPolicy::new(required=["./LICENSE", "?.txt"], forbidden=[
      ".env", "dir/key",
    ])
    .unwrap()
    .verify(rules, files(["./license", "包/文.txt", "dir\\key", "dir/.ENV"]))
    .unwrap()
  assert_eq(report.summary.missing, [])
  assert_eq(report.forbidden.map(hit => hit.path), ["dir/.ENV"])
}

///|
test "policy JSON accepts a BOM but fails closed on malformed policies" {
  let policy = @sievepath.ManifestPolicy::from_json_string(
    "\u{feff}{\"required\":[\"LICENSE\"],\"forbidden\":[\"**/*.key\"]}",
  ).unwrap()
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  assert_true(
    policy.verify(rules, files(["LICENSE"])).unwrap().summary.passed(),
  )
  for
    bad in [
      "", "null", "[]", "{}", "{\"required\":[]}", "{\"forbidden\":false}", "{\"required\":[1]}",
      "{\"required\":[\"file\"],\"forbiden\":[\"*.key\"]}", "{\"required\":[\"a\"],\"required\":[\"b\"]}",
      "{\"forbidden\":[\"!secret\"]}",
    ] {
    assert_true(@sievepath.ManifestPolicy::from_json_string(bad) is Err(_))
  }
  for
    bad in [
      "", "!", "dir/", "x/../y", "x/./y", "bad[", "#comment", "a\nb", "a\u{0000}",
    ] {
    assert_true(@sievepath.ManifestPolicy::new(required=[bad]) is Err(_))
    assert_true(@sievepath.ManifestPolicy::new(forbidden=[bad]) is Err(_))
  }
}

///|
test "invalid rule syntax and late invalid entries reject the entire check" {
  let policy = @sievepath.ManifestPolicy::new(forbidden=["*"]).unwrap()
  let bad = @sievepath.RuleSet::from_gitignore("bad[").unwrap()
  assert_true(policy.verify(bad, []) is Err(_))
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  let batches = [files(["file"]), files(["../outside"])]
  assert_true(policy.verify_batches(rules, batches.iter(), _ => ()) is Err(_))
}

///|
test "batch boundaries never finalize requirements early or change evidence" {
  let policy = @sievepath.ManifestPolicy::new(required=["a", "b", "c", "d"], forbidden=[
    "b", "a",
  ]).unwrap()
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  let whole = policy.verify(rules, files(["a", "b", "c"])).unwrap()
  assert_eq(whole.summary.missing, ["d"])
  let hits = []
  let batches = [files(["a"]), [], files(["b", "c"])]
  let summary = policy
    .verify_batches(rules, batches.iter(), hit => hits.push(hit))
    .unwrap()
  assert_eq(summary, whole.summary)
  assert_eq(hits, whole.forbidden)
  let clean = policy.verify(rules, files(["c"])).unwrap()
  assert_eq(clean.summary.missing, ["a", "b", "d"])
}

///|
test "JSON and text escape file names and policy evidence" {
  let policy = @sievepath.ManifestPolicy::new(required=["/x\"y"], forbidden=[
    "*.txt",
  ]).unwrap()
  let rules = @sievepath.RuleSet::from_gitignore("").unwrap()
  let report = policy.verify(rules, files(["a\"\nb.txt"])).unwrap()
  assert_eq(
    report.to_json_string(),
    "{\"passed\":false,\"included_files\":1,\"ignored_files\":0,\"missing\":[\"/x\\\"y\"],\"forbidden_count\":1,\"forbidden\":[{\"path\":\"a\\\"\\nb.txt\",\"pattern\":\"*.txt\"}]}",
  )
  assert_false(report.forbidden[0].to_text().contains("\n"))
}

///|
test "streamed and one-shot reports agree even for overlapping globs and empty output" {
  let rules = @sievepath.RuleSet::from_gitignore("private/\n").unwrap()
  let policy = @sievepath.ManifestPolicy::new(
    required=["/LICENSE", "src/*.mbt"],
    forbidden=["*.pem", "**/test?.pem"],
  ).unwrap()
  for
    (paths, expected) in [
      (["LICENSE", "src/main.mbt", "private/secret.pem"], true),
      (["LICENSE", "test1.pem", "nested/test2.pem"], false),
      ([], false),
    ] {
    let report = policy.verify(rules, files(paths)).unwrap()
    let records = []
    let batches = paths.iter().map(path => files([path]))
    let summary = policy
      .verify_batches(rules, batches, hit => {
        if !records.is_empty() {
          records.push(",")
        }
        records.push(hit.to_json_string())
      })
      .unwrap()
    let buf = StringBuilder()
    for chunk in summary.json_chunks(records.iter()) {
      buf.write_string(chunk)
    }
    assert_eq(buf.to_string(), report.to_json_string())
    assert_eq(summary.passed(), expected)
    let text = report.to_text()
    assert_eq(text.has_prefix("PASS"), summary.passed())
    assert_eq(text.contains("[forbidden]"), summary.forbidden_count > 0)
    assert_eq(text.contains("[missing]"), !summary.missing.is_empty())
  }
}

///|
test "required-only policy still validates later batches after all globs match" {
  let rules = @sievepath.RuleSet::from_gitignore("*.bak").unwrap()
  let policy = @sievepath.ManifestPolicy::new(required=["**"]).unwrap()
  let batches = [files(["first"]), files(["second", "third.bak"])]
  let summary = policy
    .verify_batches(rules, batches.iter(), _ => abort("unexpected match"))
    .unwrap()
  assert_eq(summary.included_files, 2)
  assert_eq(summary.ignored_files, 1)
  assert_true(summary.passed())
  batches.push(files(["../outside"]))
  assert_true(policy.verify_batches(rules, batches.iter(), _ => ()) is Err(_))
}
