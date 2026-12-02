///|
test "core option and input constructors preserve defaults" {
  let opts = @sievepath.EvalOptions::default()
  assert_true(opts.prune_ignored_dirs)
  assert_true(opts.case_sensitive)

  let custom = @sievepath.EvalOptions::new(
    prune_ignored_dirs=false,
    case_sensitive=false,
  )
  assert_false(custom.prune_ignored_dirs)
  assert_false(custom.case_sensitive)

  let src = @sievepath.RuleSource::new(".gitignore", "", 3, "*.log")
  assert_eq(src.file, ".gitignore")
  assert_eq(src.line, 3)

  let file_in = @sievepath.RuleFileInput::new(
    "apps/web/.gitignore", "apps/web", "dist/\n",
  )
  assert_eq(file_in.scope_dir, "apps/web")

  let file_entry = @sievepath.PathEntry::new("src/main.mbt")
  assert_false(file_entry.is_dir)
  let dir_entry = @sievepath.PathEntry::new("dist", is_dir=true)
  assert_true(dir_entry.is_dir)
}
