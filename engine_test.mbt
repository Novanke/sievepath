///|
test "hierarchical cascade prioritizes deeper directory rules regardless of input order" {
  let child_file = @sievepath.RuleFileInput::new(
    "packages/web/.gitignore", "packages/web", "!*.generated.ts\nlocal.tmp\n",
  )
  let root_file = @sievepath.RuleFileInput::new(
    ".gitignore", "", "*.generated.ts\n*.log\n",
  )
  // 故意先传子目录再传根目录，验证引擎自动按作用域深度排序
  let rules = @sievepath.RuleSet::from_files([child_file, root_file]).unwrap()

  assert_eq(rules.is_ignored("packages/api/schema.generated.ts"), Ok(true))
  assert_eq(rules.is_ignored("packages/web/schema.generated.ts"), Ok(false))
  assert_eq(rules.is_ignored("packages/web/local.tmp"), Ok(true))
  assert_eq(rules.is_ignored("packages/api/local.tmp"), Ok(false))
  assert_eq(rules.is_ignored("packages/web/debug.log"), Ok(true))
}

///|
test "directory pruning blocks negations inside an ignored parent directory" {
  let rules = @sievepath.RuleSet::from_gitignore("dist/\n!dist/keep.js\n").unwrap()

  // 标准 Git 剪枝模式：父目录 dist 被忽略，子文件反选无法生效
  assert_eq(rules.is_ignored("dist", is_dir=true), Ok(true))
  assert_eq(rules.is_ignored("dist/keep.js"), Ok(true))
  assert_eq(rules.should_enter_dir("dist"), Ok(false))

  // 显式先放行目录、再忽略目录内全部内容、再放行特定文件 -> 正常生效
  let unlocked = @sievepath.RuleSet::from_gitignore("dist/*\n!dist/keep.js\n").unwrap()
  assert_eq(unlocked.is_ignored("dist", is_dir=true), Ok(false))
  assert_eq(unlocked.is_ignored("dist/other.js"), Ok(true))
  assert_eq(unlocked.is_ignored("dist/keep.js"), Ok(false))
  assert_eq(unlocked.should_enter_dir("dist"), Ok(true))
}

///|
test "flat mode supports dockerignore-style negation under ignored directories" {
  let opts = @sievepath.EvalOptions::new(prune_ignored_dirs=false)
  let rules = @sievepath.RuleSet::from_gitignore(
    "dist/\n!dist/keep.js\n",
    options=opts,
  ).unwrap()

  assert_eq(rules.is_ignored("dist/other.js"), Ok(true))
  assert_eq(rules.is_ignored("dist/keep.js"), Ok(false))
  // 存在否定规则时，扁平模式遍历器需继续深入检查子路径
  assert_eq(rules.should_enter_dir("dist"), Ok(true))

  let pure_ignore = @sievepath.RuleSet::from_gitignore("dist/\n", options=opts).unwrap()
  assert_eq(pure_ignore.should_enter_dir("dist"), Ok(false))
}

///|
test "parse_issues records syntax errors without breaking valid rules" {
  let rules = @sievepath.RuleSet::from_gitignore("*.log\nbad[class\nbuild/\n").unwrap()
  assert_eq(rules.parse_issues.length(), 1)
  assert_eq(rules.parse_issues[0].source.line, 2)
  assert_eq(rules.is_ignored("app.log"), Ok(true))
  assert_eq(rules.is_ignored("build/out.wasm"), Ok(true))
}
