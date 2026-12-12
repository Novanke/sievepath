///|
test "glob_match supports wildcards, char classes, negation classes, and anchoring" {
  assert_eq(@sievepath.glob_match("*.mbt", "src/core/main.mbt"), Ok(true))
  assert_eq(@sievepath.glob_match("/*.mbt", "src/core/main.mbt"), Ok(false))
  assert_eq(@sievepath.glob_match("/*.mbt", "main.mbt"), Ok(true))

  assert_eq(
    @sievepath.glob_match("test_[0-9]?.mbt", "a/b/test_4a.mbt"),
    Ok(true),
  )
  assert_eq(
    @sievepath.glob_match("test_[!0-9]?.mbt", "a/b/test_4a.mbt"),
    Ok(false),
  )
  assert_eq(
    @sievepath.glob_match("test_[!0-9]?.mbt", "a/b/test_xa.mbt"),
    Ok(true),
  )

  // 目录限定规则仅在目标是目录时命中
  assert_eq(@sievepath.glob_match("dist/", "dist", is_dir=false), Ok(false))
  assert_eq(@sievepath.glob_match("dist/", "dist", is_dir=true), Ok(true))
  assert_eq(@sievepath.glob_match("dist/", "apps/web/dist/"), Ok(true))
}

///|
test "glob_match handles globstar across zero, one, and many directories" {
  assert_eq(@sievepath.glob_match("a/**/b", "a/b"), Ok(true))
  assert_eq(@sievepath.glob_match("a/**/b", "a/x/b"), Ok(true))
  assert_eq(@sievepath.glob_match("a/**/b", "a/x/y/z/b"), Ok(true))
  assert_eq(@sievepath.glob_match("a/**/b", "c/a/x/b"), Ok(false))

  assert_eq(@sievepath.glob_match("**/gen/*.js", "gen/out.js"), Ok(true))
  assert_eq(
    @sievepath.glob_match("**/gen/*.js", "packages/app/gen/out.js"),
    Ok(true),
  )
  assert_eq(@sievepath.glob_match("docs/**", "docs/a/b/c.md"), Ok(true))
  assert_eq(@sievepath.glob_match("docs/**", "docs", is_dir=true), Ok(true))
}

///|
test "glob_match respects case sensitivity option including char ranges" {
  assert_eq(
    @sievepath.glob_match("README.[Mm][Dd]", "readme.md", case_sensitive=true),
    Ok(false),
  )
  assert_eq(
    @sievepath.glob_match("README.[Mm][Dd]", "readme.md", case_sensitive=false),
    Ok(true),
  )
  assert_eq(
    @sievepath.glob_match("[A-Z]*.log", "error.log", case_sensitive=false),
    Ok(true),
  )
}

///|
test "literal suffixes handle empty prefixes, escapes, and ASCII case folding" {
  assert_true(@sievepath.match_segment_atoms([], ""))
  assert_false(@sievepath.match_segment_atoms([], "a"))
  assert_false(@sievepath.match_segment_atoms([@sievepath.Literal('a')], ""))
  assert_eq(@sievepath.glob_match("file.log", "xfile.log"), Ok(false))
  assert_eq(@sievepath.glob_match("*.log", ".log"), Ok(true))
  assert_eq(@sievepath.glob_match("*\\*.log", "🦊*.log"), Ok(true))
  assert_eq(@sievepath.glob_match("*\\*.log", "🦊x.log"), Ok(false))
  assert_eq(@sievepath.glob_match("*.LOG", "🦊.log"), Ok(false))
  assert_eq(
    @sievepath.glob_match("*.LOG", "🦊.log", case_sensitive=false),
    Ok(true),
  )
  assert_eq(
    @sievepath.glob_match("É*.LOG", "é.log", case_sensitive=false),
    Ok(false),
  )
}

///|
test "a folded ASCII suffix preserves the wildcard unit in each matching mode" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false)
  let rules = @sievepath.RuleSet::from_gitignore("?.LOG\n", options~).unwrap()
  assert_eq(rules.is_ignored("a.log"), Ok(true))
  assert_eq(rules.is_ignored("🦊.log"), Ok(false))
  assert_eq(
    @sievepath.glob_match("?.LOG", "🦊.log", case_sensitive=false),
    Ok(true),
  )
}

///|
test "ReDoS-free DP matcher completes pathological patterns deterministically" {
  // 经典回溯灾难输入：大量 `*` 叠加不匹配尾字符，朴素递归会在指数时间卡死
  let pat = "a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*b"
  let buf = StringBuilder()
  for i = 0; i < 160; i = i + 1 {
    ignore(i)
    buf.write_char('a')
  }
  let text = buf.to_string()
  assert_eq(@sievepath.glob_match(pat, text), Ok(false))
  assert_eq(@sievepath.glob_match(pat, text + "b"), Ok(true))

  // 多层 `**` 叠加长路径段同样保持多项式时间完成
  let seg_pat = "**/x/**/x/**/x/**/x/**/y"
  let long_path = "x/x/x/x/x/x/x/x/x/x/x/x/x/x/x/x/z"
  assert_eq(@sievepath.glob_match(seg_pat, long_path), Ok(false))
  assert_eq(@sievepath.glob_match(seg_pat, long_path + "/y"), Ok(true))
}
