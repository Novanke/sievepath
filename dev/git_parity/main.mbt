///|
fn filter_verdicts(root : String, fold : Bool) -> Map[String, Bool] {
  let json = try! @json.parse(filter_json(root, fold)[:])
  guard json is Object(obj) else { abort("expected filter object") }
  let results : Map[String, Bool] = Map([])
  for (key, ignored) in [("included", false), ("ignored", true)] {
    guard obj[key] is Array(entries) else { abort("missing " + key) }
    for entry in entries {
      guard entry is Object(fields) && fields["path"] is String(path) else {
        abort("invalid path record")
      }
      if results.contains(path) {
        abort("duplicate filter record: " + path)
      }
      results[path] = ignored
    }
  }
  results
}

///|
fn check_tree(
  root : String,
  fixtures : Array[Fixture],
  input : String,
  fold : Bool,
) -> Int32 {
  let ignored : Map[String, Bool] = Map([])
  for path in git_ignored(root, input, fold).split("\u{0000}") {
    if !path.is_empty() {
      ignored[path.to_owned()] = true
    }
  }
  let actual = filter_verdicts(root, fold)
  let mut errors = 0
  let options = @sieve.EvalOptions::new(case_sensitive=!fold)
  for fixture in fixtures {
    let rules = @sieve.RuleSet::from_files(fixture.rules, options~).unwrap()
    if !rules.parse_issues.is_empty() {
      abort("generator produced invalid rules: " + fixture.prefix)
    }
    for file in fixture.files {
      let full = fixture.prefix + file
      let expected = ignored.contains(full)
      let explanation = rules.explain_detailed(file).unwrap()
      let single = @sieve.explain_from_files(fixture.rules, file, options~).unwrap()
      let verdict = explanation.decision.verdict == @sieve.Ignored
      if actual.get(full) != Some(expected) ||
        verdict != expected ||
        explanation != single {
        if errors < 3 {
          println(
            "\{full} core.ignoreCase=\{fold} git_ignored=\{expected} sdk_ignored=\{verdict} filter_agrees=\{actual.get(full) == Some(expected)} trace_agrees=\{explanation == single}",
          )
          for rule in fixture.rules {
            println("  \{rule.file} " + Json::string(rule.content).stringify())
          }
        }
        errors += 1
      }
    }
  }
  println(
    "core.ignoreCase=\{fold}: Git ignored \{ignored.length()}, differences \{errors}",
  )
  errors
}

///|
fn main {
  with_tree((root, seed) => {
    let rng : Generator = { state: seed, }
    let fixtures = Array::makei(48, i => generate(rng, i))
    let input = StringBuilder()
    let mut total = 0
    for fixture in fixtures {
      for rule in fixture.rules {
        write(root, fixture.prefix + rule.file, rule.content)
      }
      for file in fixture.files {
        let path = fixture.prefix + file
        write(root, path, "")
        input.write_string(path)
        input.write_char('\u{0000}')
        total += 1
      }
    }
    println(
      "Git parity: seed=\{seed}, \{fixtures.length()} projects, \{total} files",
    )
    let paths = input.to_string()
    let exact = check_tree(root, fixtures, paths, false)
    let folded = check_tree(root, fixtures, paths, true)
    if exact + folded > 0 {
      abort("Git parity failed for seed \{seed}")
    }
  })
}
