///|
extern "js" fn make_scoped_diff_fixture() -> String =
  #| () => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const parent = fs.realpathSync(require("node:os").tmpdir());
  #|   return fs.mkdtempSync(path.join(parent, "sievepath-scoped-diff-"));
  #| }

///|
extern "js" fn write_scoped_diff_fixture(
  directory : String,
  relative : String,
  content : String,
) -> Unit =
  #| (directory, relative, content) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const file = path.join(directory, relative);
  #|   fs.mkdirSync(path.dirname(file), { recursive: true });
  #|   fs.writeFileSync(file, content, "utf8");
  #| }

///|
extern "js" fn remove_scoped_diff_fixture(directory : String) -> Unit =
  #| directory => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const parent = fs.realpathSync(require("node:os").tmpdir());
  #|   if (fs.realpathSync(directory) !== directory ||
  #|       path.dirname(directory) !== parent ||
  #|       !path.basename(directory).startsWith("sievepath-scoped-diff-")) {
  #|     throw new Error("Scoped diff fixture directory moved");
  #|   }
  #|   fs.rmSync(directory, { recursive: true, force: true });
  #| }

///|
test "scoped diff retains parent ignores and nested negations" {
  let directory = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(directory)
  write_scoped_diff_fixture(directory, ".gitignore", "app/**\n")
  write_scoped_diff_fixture(directory, "app/dist/.gitignore", "!keep.wasm\n")
  write_scoped_diff_fixture(directory, "app/dist/drop.wasm", "")
  write_scoped_diff_fixture(directory, "app/dist/keep.wasm", "")
  write_scoped_diff_fixture(directory, "app/restore.txt", "")

  // The selected app/.gitignore has no on-disk file.
  let report = compare_scoped_directory(
    directory,
    "./app//",
    "!restore.txt\n",
    "!dist/\n",
    cli_eval_options(false, false),
  ).unwrap()
  assert_eq(report.newly_ignored.map(change => change.path), ["app/restore.txt"])
  assert_eq(report.newly_included.map(change => change.path), [
    "app/dist", "app/dist/keep.wasm",
  ])
  assert_eq(report.unchanged_ignored, 2)
  assert_eq(report.unchanged_included, 2)
  assert_true(report.invalid_paths.is_empty())

  let restored = report.newly_included[1]
  match restored.before.reason {
    @sieve.BlockedByIgnoredParent(parent, _, source) => {
      assert_eq(parent, "app/dist")
      assert_eq(source.file, ".gitignore")
      assert_eq(source.raw_line, "app/**")
    }
    _ => fail("expected the unchanged root rule to prune app/dist")
  }
  let source = restored.after.effective_rule().unwrap()
  assert_eq(source.file, "app/dist/.gitignore")
  assert_eq(source.scope_dir, "app/dist")
  assert_eq(source.line, 1)
  assert_eq(source.raw_line, "!keep.wasm")
  assert_eq(
    report.newly_ignored[0].before.effective_rule().unwrap().file,
    "app/.gitignore",
  )
}

///|
test "scoped diff replaces the physical root rule and validates the scope" {
  let directory = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(directory)
  write_scoped_diff_fixture(directory, ".gitignore", "app/\n")
  write_scoped_diff_fixture(directory, "app/dist/.gitignore", "!keep.wasm\n")
  write_scoped_diff_fixture(directory, "app/dist/keep.wasm", "")
  let options = cli_eval_options(false, false)
  let report = compare_scoped_directory(
    directory, ".", "app/\n", "app/**\n!app/dist/\n", options,
  ).unwrap()
  assert_eq(report.newly_included.map(change => change.path), [
    "app", "app/dist", "app/dist/keep.wasm",
  ])
  assert_true(report.newly_ignored.is_empty())
  assert_true(
    compare_scoped_directory(directory, "../app", "", "", options) is Err(_),
  )
  assert_true(
    compare_scoped_directory(directory, "missing", "", "", options) is Err(_),
  )
}

///|
test "scoped diff keeps POSIX literal backslashes in the selected directory" {
  if !host_uses_windows_paths() {
    let directory = make_scoped_diff_fixture()
    defer remove_scoped_diff_fixture(directory)
    write_scoped_diff_fixture(directory, "literal\\name/item.txt", "")
    write_scoped_diff_fixture(directory, "literal/name/item.txt", "")
    let report = compare_scoped_directory(
      directory,
      "literal\\name",
      "*.txt\n",
      "",
      cli_eval_options(false, false),
    ).unwrap()
    assert_eq(report.newly_included.map(change => change.path), [
      "literal\\name/item.txt",
    ])
    assert_true(report.newly_ignored.is_empty())
  }
}

///|
fn compare_scoped_directory(
  dir : String,
  scope : String,
  before_text : String,
  after_text : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.ImpactReport, String] {
  let entries : Array[@sieve.PathEntry] = []
  let before = @sieve.RuleSet::from_gitignore(before_text, options~).unwrap()
  let after = @sieve.RuleSet::from_gitignore(after_text, options~).unwrap()
  scan_scoped_diff_rules(dir, scope, before, after, options, "", row => {
    entries.push(@sieve.PathEntry::new(row[1], is_dir=row[0] == "D"))
  }).map(pair => @sieve.compare_rulesets(pair.0, pair.1, entries))
}
