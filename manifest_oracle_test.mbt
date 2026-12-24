///|
/// Closed-world reference model. Expected outcomes use only the fixture
/// states below, never a glob matcher, a RuleSet or a filtered snapshot.
fn check_release_case(
  tree : String,
  license : String,
  secret : String,
  exclude : String,
  prune : Bool,
  strict : Bool,
) -> Unit raise {
  let file = tree == "file"
  let has_app = tree == "app" || tree == "both"
  let has_map = tree == "map" || tree == "both"
  let app_visible = has_app && !(prune && exclude == "dist/")
  let map_visible = has_map && exclude == ""
  let license_visible = license == "file"
  let secret_visible = secret == "file"
  let expected : Array[(String, String)] = []
  if !license_visible {
    expected.push(("/LICENSE", license))
  }
  if !(app_visible || map_visible || (file && !strict)) {
    expected.push(("dist/**", "glob"))
  }
  if !app_visible {
    expected.push(("dist/app.js", if has_app { "pruned" } else { "absent" }))
  }
  let visible = [
      file, app_visible, map_visible, license_visible, secret_visible,
    ]
    .filter(b => b)
    .length()
  let excluded = [
      has_app && !app_visible,
      has_map && !map_visible,
      license == "ignored",
      secret == "ignored",
    ]
    .filter(b => b)
    .length()

  let entries = []
  if tree != "absent" {
    entries.push(@sievepath.PathEntry::new("dist", is_dir=!file))
  }
  if has_app {
    entries.push(@sievepath.PathEntry::new("dist/app.js"))
  }
  if has_map {
    entries.push(@sievepath.PathEntry::new("dist/app.map"))
  }
  if license != "absent" {
    entries.push(
      @sievepath.PathEntry::new("LICENSE", is_dir=license == "directory"),
    )
  }
  if secret != "absent" {
    entries.push(@sievepath.PathEntry::new("prod.key"))
  }
  let lines = [exclude, "!dist/app.js"]
  if license == "ignored" {
    lines.push("/LICENSE")
  }
  if secret == "ignored" {
    lines.push("*.key")
  }
  let rules = @sievepath.RuleSet::from_gitignore(
    lines.join("\n"),
    options=@sievepath.EvalOptions::new(prune_ignored_dirs=prune),
  ).unwrap()
  let base = @sievepath.ManifestPolicy::new(
    required=["/LICENSE", "dist/**", "dist/app.js"],
    forbidden=["*.key", "/prod.key"],
  ).unwrap()
  let policy = if strict { base.with_strict_contents() } else { base }
  let hits = []
  let check = policy
    .check_batches(
      rules,
      entries.iter().map(e => [e]),
      f => hits.push((f.path, f.pattern)),
      explain=true,
    )
    .unwrap()
  let actual = check.missing_details
    .unwrap()
    .map(d => {
      (
        d.pattern,
        match d.reason {
          NotFound => "absent"
          IsDirectory => "directory"
          NoIncludedMatch => "glob"
          Ignored(BlockedByIgnoredParent("dist", _, _)) => "pruned"
          Ignored(MatchedRule(_, _, _)) => "ignored"
          _ => "unexpected evidence"
        },
      )
    })
  let context = (tree, license, secret, exclude, prune, strict)
  assert_eq((context, actual), (context, expected))
  assert_eq(check.summary.missing, expected.map(pair => pair.0))
  assert_eq(check.summary.included_files, visible)
  assert_eq(check.summary.ignored_files, excluded)
  assert_eq(hits, if secret_visible { [("prod.key", "*.key")] } else { [] })
  assert_eq(check.summary.forbidden_count, hits.length())
  assert_eq(check.summary.passed(), expected.is_empty() && !secret_visible)
}

///|
test "release truth table: 864 snapshots and mode combinations across singleton batches" {
  let mut count = 0
  for tree in ["absent", "file", "empty", "app", "map", "both"] {
    for license in ["absent", "directory", "file", "ignored"] {
      for secret in ["absent", "file", "ignored"] {
        for exclude in ["", "dist/", "dist/*"] {
          for prune in [true, false] {
            for strict in [true, false] {
              check_release_case(tree, license, secret, exclude, prune, strict)
              count += 1
            }
          }
        }
      }
    }
  }
  assert_eq(count, 864)
}
