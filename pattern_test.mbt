///|
test "parse_ignore_line classifies comments, blanks, escapes, and negations" {
  let src1 = @sievepath.RuleSource::new(".gitignore", "", 1, "   \t  ")
  assert_eq(@sievepath.parse_ignore_line("   \t  ", 0, src1, []), Blank)

  let src2 = @sievepath.RuleSource::new(".gitignore", "", 2, "# comment")
  assert_eq(@sievepath.parse_ignore_line("# comment", 0, src2, []), Comment)

  // 转义的 `#` 与 `!` 应作为字面量而非注释或否定
  let r_hash = @sievepath.compile_rule("\\#draft.md").unwrap()
  assert_eq(r_hash.action, @sievepath.Ignore)
  assert_false(r_hash.anchored)

  let r_bang = @sievepath.compile_rule("\\!important.txt").unwrap()
  assert_eq(r_bang.action, @sievepath.Ignore)

  // 正常否定与目录限定
  let r_neg = @sievepath.compile_rule("!dist/keep.js").unwrap()
  assert_eq(r_neg.action, @sievepath.Include)
  assert_true(r_neg.anchored)
  assert_false(r_neg.dir_only)

  let r_dir = @sievepath.compile_rule("node_modules/").unwrap()
  assert_true(r_dir.dir_only)
  assert_false(r_dir.anchored)
}

///|
test "compile_rule handles trailing spaces, globstar collapse, and char classes" {
  // 未转义尾随空格被剥离，转义空格保留
  let r1 = @sievepath.compile_rule("*.log   ").unwrap()
  assert_eq(r1.normalized_pattern, "*.log")

  let r2 = @sievepath.compile_rule("space\\   ").unwrap()
  assert_eq(r2.normalized_pattern, "space ")

  // 连续 `**/**` 自动折叠为单个 GlobStar
  let r3 = @sievepath.compile_rule("src/**/**/test_[0-9]?.mbt").unwrap()
  assert_true(r3.anchored)
  assert_eq(r3.segments.length(), 3)
  assert_eq(r3.segments[1], @sievepath.GlobStar)

  // Windows 反斜杠路径写法触发可移植性提示
  let r_win = @sievepath.compile_rule("build\\output.js").unwrap()
  assert_true(r_win.has_backslash_hint)
}

///|
test "compile_rule reports precise syntax errors for malformed patterns" {
  assert_eq(@sievepath.compile_rule("!"), Err(@sievepath.EmptyPattern))
  assert_eq(@sievepath.compile_rule("///"), Err(@sievepath.EmptyPattern))
  assert_eq(
    @sievepath.compile_rule("file[abc"),
    Err(@sievepath.UnclosedCharClass(4)),
  )
  assert_eq(
    @sievepath.compile_rule("file[]"),
    Err(@sievepath.EmptyCharClass(4)),
  )
  assert_eq(
    @sievepath.compile_rule("file[!]"),
    Err(@sievepath.EmptyCharClass(4)),
  )
  let r_literal_bracket = @sievepath.compile_rule("[]a].txt").unwrap()
  assert_eq(r_literal_bracket.segments.length(), 1)
  assert_eq(
    @sievepath.compile_rule("file[z-a]"),
    Err(@sievepath.InvalidCharRange(5, 'z', 'a')),
  )
  assert_eq(@sievepath.compile_rule("abc\\"), Err(@sievepath.TrailingEscape(3)))
}
