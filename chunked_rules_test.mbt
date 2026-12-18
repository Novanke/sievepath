///|
fn read_chunks(
  chunks : Array[String],
  options : @sievepath.EvalOptions,
) -> @sievepath.RuleSet {
  @sievepath.RuleSet::from_chunks(
    emit => {
      for chunk in chunks {
        emit(chunk)
      }
      (Ok(()) : Result[Unit, String])
    },
    options~,
  ).unwrap()
}

///|
test "every scalar boundary preserves source evidence in both matching modes" {
  let text = "\u{FEFF}#🎯\r\n*.log\r\n!\u{FEFF}keep.log\n[\n\\#x\n  \n🦊.txt"
  let scalars = text.to_array()
  for flat in [false, true] {
    let options = @sievepath.EvalOptions::new(prune_ignored_dirs=!flat)
    let expected = @sievepath.RuleSet::from_gitignore(text, options~).unwrap()
    for cut in 0..<(scalars.length() + 1) {
      let chunks = [
        "",
        String::from_array(scalars[:cut].to_owned()),
        "",
        String::from_array(scalars[cut:].to_owned()),
        "",
      ]
      assert_eq(read_chunks(chunks, options), expected)
    }
    assert_eq(read_chunks(scalars.map(c => c.to_string()), options), expected)
    assert_eq(read_chunks([], options).rules.length(), 0)
  }
}

///|
test "large blocks and unfinished comments do not shift IDs or line numbers" {
  let options = @sievepath.EvalOptions::default()
  let block = "x".repeat(65536)
  let chunks = [
    "\u{FEFF}",
    "#",
    block,
    block,
    "\r",
    "\n",
    "long-rule-🦊.log\r\n#" + block + "\n",
    "ab",
    "#cd\n",
    "#",
    block,
  ]
  let streamed = read_chunks(chunks, options)
  assert_eq(
    streamed,
    @sievepath.RuleSet::from_gitignore(chunks.join("")).unwrap(),
  )
  assert_eq(streamed.rules[0].source.raw_line, "long-rule-🦊.log\r")
  assert_eq(streamed.rules[1].source.line, 4)
}

///|
test "late read failure never returns a partial program" {
  let outcome = @sievepath.RuleSet::from_chunks(emit => {
    emit("*.tmp\n!\n#")
    emit("still a comment\npartial")
    Err(77)
  })
  assert_eq(outcome, Err(77))
}

///|
test "two views share unchanged programs with independent numbering and provenance" {
  let options = @sievepath.EvalOptions::new(case_sensitive=false).with_posix_paths()
  let child = read_chunks(["!keep.", "LOG\r\n[\n", "!🦊.tmp"], options)
  let sibling = read_chunks(["ignored.*\n"], options)
  let files = [
    (@sievepath.RuleFileLocation::new("z/.gitignore", "z"), sibling),
    (@sievepath.RuleFileLocation::new("sub/.gitignore", "./sub/"), child),
  ]
  let views = []
  for text in ["*.log\n", "*.tmp\n*.log\n!\n"] {
    let all = files.copy()
    all.push(
      (
        @sievepath.RuleFileLocation::new("root", ""),
        read_chunks([text], options),
      ),
    )
    let actual = @sievepath.RuleSet::compose_shared(all, options~).unwrap()
    let expected = @sievepath.RuleSet::from_files(
      [
        @sievepath.RuleFileInput::new("z/.gitignore", "z", "ignored.*\n"),
        @sievepath.RuleFileInput::new(
          "sub/.gitignore", "./sub/", "!keep.LOG\r\n[\n!🦊.tmp",
        ),
        @sievepath.RuleFileInput::new("root", "", text),
      ],
      options~,
    ).unwrap()
    assert_eq(actual, expected)
    assert_eq(
      actual.audit().to_json_string(),
      expected.audit().to_json_string(),
    )
    assert_eq(
      actual.explain_detailed("sub/keep.log"),
      expected.explain_detailed("sub/keep.log"),
    )
    views.push(actual)
  }
  assert_eq(views[0].rules[2].id, 3)
  assert_eq(views[1].rules[3].id, 4)
  assert_eq(child.rules[0].id, 1)
  assert_eq(child.rules[0].source.scope_dir, "")
}

///|
test "composition rejects invalid scopes, mismatched options and nested programs" {
  let root = @sievepath.RuleFileLocation::new("file", "")
  let bad = @sievepath.RuleFileLocation::new("file", "../other")
  let plain = @sievepath.RuleSet::from_gitignore("*.tmp").unwrap()
  assert_true(@sievepath.RuleSet::compose_shared([(bad, plain)]) is Err(_))
  assert_true(
    @sievepath.RuleSet::compose_shared(
      [(root, plain)],
      options=@sievepath.EvalOptions::new(prune_ignored_dirs=false),
    )
    is Err(_),
  )
  for text in ["*.tmp", "!"] {
    let nested = @sievepath.RuleSet::from_gitignore(text, scope_dir="nested").unwrap()
    assert_true(@sievepath.RuleSet::compose_shared([(root, nested)]) is Err(_))
  }
}
