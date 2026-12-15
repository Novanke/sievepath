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
test "trailing globstar ignores contents and leaves the directory open for exceptions" {
  let rules = @sievepath.RuleSet::from_gitignore("dist/**\n!dist/keep.wasm\n").unwrap()
  assert_eq(rules.should_enter_dir("dist"), Ok(true))
  assert_eq(rules.is_ignored("dist/drop.wasm"), Ok(true))
  let kept = rules.explain_detailed("dist/keep.wasm").unwrap()
  assert_eq(kept.decision.verdict, @sievepath.Included)
  assert_eq(kept.decision.effective_rule().unwrap().line, 2)
  assert_eq(kept.blocked_negations.length(), 0)
  assert_eq(rules.audit().error_count, 0)

  let directory_excluded = @sievepath.RuleSet::from_gitignore(
    "dist/\n!dist/sub/**\n",
  ).unwrap()
  let sub = directory_excluded
    .explain_detailed("dist/sub", is_dir=true)
    .unwrap()
  assert_eq(sub.decision.verdict, @sievepath.Ignored)
  assert_eq(sub.blocked_negations.length(), 0)
  let descendant = directory_excluded.explain_detailed("dist/sub/file").unwrap()
  assert_eq(descendant.blocked_negations.length(), 1)
}

///|
test "nested exceptions require each descendant directory excluded by globstar to be reopened" {
  let blocked = @sievepath.RuleSet::from_gitignore(
    "pkg/**/dist/**\n!pkg/dist/sub/keep.wasm\n",
  ).unwrap()
  assert_eq(blocked.should_enter_dir("pkg/dist"), Ok(true))
  assert_eq(blocked.should_enter_dir("pkg/dist/sub"), Ok(false))
  assert_eq(blocked.is_ignored("pkg/dist/sub/keep.wasm"), Ok(true))

  let reopened = @sievepath.RuleSet::from_gitignore(
    "pkg/**/dist/**\n!pkg/dist/sub/\n!pkg/dist/sub/keep.wasm\n",
  ).unwrap()
  assert_eq(reopened.should_enter_dir("pkg/dist/sub"), Ok(true))
  assert_eq(reopened.is_ignored("pkg/dist/sub/keep.wasm"), Ok(false))
  assert_eq(reopened.is_ignored("pkg/dist/sub/drop.wasm"), Ok(true))
  assert_eq(reopened.is_ignored("pkg/deep/dist/drop.wasm"), Ok(true))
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

///|
test "each UTF-8 rule file skips its leading BOM and retains line numbers" {
  let root = @sievepath.RuleFileInput::new(
    ".gitignore", "", "\u{FEFF}*.log\r\n\u{FEFF}literal.tmp\r\nbad[\r\n",
  )
  let child = @sievepath.RuleFileInput::new(
    "docs/.gitignore", "docs", "\u{FEFF}!keep.log\r\n",
  )
  let rules = @sievepath.RuleSet::from_files([root, child]).unwrap()
  assert_eq(rules.is_ignored("debug.log"), Ok(true))
  assert_eq(rules.is_ignored("docs/debug.log"), Ok(true))
  let kept = rules.explain("docs/keep.log").unwrap()
  assert_eq(kept.verdict, @sievepath.Included)
  let source = kept.effective_rule().unwrap()
  assert_eq(source.file, "docs/.gitignore")
  assert_eq(source.line, 1)
  assert_eq(source.raw_line, "!keep.log\r")
  assert_eq(rules.is_ignored("literal.tmp"), Ok(false))
  assert_eq(rules.is_ignored("\u{FEFF}literal.tmp"), Ok(true))
  assert_eq(rules.parse_issues.length(), 1)
  assert_eq(rules.parse_issues[0].source.line, 3)
}

///|
test "a BOM-only file is empty and a second BOM is literal" {
  let empty = @sievepath.RuleSet::from_gitignore("\u{FEFF}").unwrap()
  assert_eq(empty.rules.length(), 0)
  assert_eq(empty.parse_issues.length(), 0)
  let rules = @sievepath.RuleSet::from_gitignore("\u{FEFF}\u{FEFF}literal").unwrap()
  assert_eq(rules.is_ignored("literal"), Ok(false))
  assert_eq(rules.is_ignored("\u{FEFF}literal"), Ok(true))
  assert_eq(@sievepath.glob_match("\u{FEFF}literal", "literal"), Ok(false))
}

///|
test "Git rules match named bracket classes as one character" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "release-[[:digit:]].zip\nlogs/[![:digit:]].log\ncache/[x[:xdigit:]].tmp\n",
  ).unwrap()
  assert_eq(rules.parse_issues.length(), 0)
  assert_eq(rules.is_ignored("release-7.zip"), Ok(true))
  assert_eq(rules.is_ignored("release-d].zip"), Ok(false))
  assert_eq(rules.is_ignored("logs/q.log"), Ok(true))
  assert_eq(rules.is_ignored("logs/7.log"), Ok(false))
  assert_eq(rules.is_ignored("cache/F.tmp"), Ok(true))
  assert_eq(rules.is_ignored("cache/x.tmp"), Ok(true))
  assert_eq(rules.is_ignored("cache/g.tmp"), Ok(false))
  let decision = rules.explain("release-7.zip").unwrap()
  assert_eq(
    decision.effective_rule().unwrap().raw_line,
    "release-[[:digit:]].zip",
  )

  let unknown = @sievepath.RuleSet::from_gitignore("[![:unknown:]x].txt\n").unwrap()
  assert_eq(unknown.is_ignored("q.txt"), Ok(false))
  assert_eq(unknown.is_ignored("x.txt"), Ok(false))
}

///|
test "Git rules preserve significant slash spelling while generic glob normalizes it" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "dist//keep.wasm\n//dist/public.wasm\ndist/sub//\ndist\\/drop.wasm\n\\/dist/also-keep.wasm\n",
  ).unwrap()
  assert_eq(rules.is_ignored("dist/keep.wasm"), Ok(false))
  assert_eq(rules.is_ignored("dist/public.wasm"), Ok(false))
  assert_eq(rules.is_ignored("dist/sub/keep.wasm"), Ok(false))
  assert_eq(rules.is_ignored("dist/drop.wasm"), Ok(true))
  assert_eq(rules.is_ignored("dist/also-keep.wasm"), Ok(false))
  assert_eq(
    @sievepath.glob_match("dist//keep.wasm", "dist/keep.wasm"),
    Ok(true),
  )
}

///|
test "Git ignore wildcard consumes UTF-8 bytes and generic glob consumes scalars" {
  let text = "one/?.log\ntwo/??.log\nthree/???.log\nfour/????.log\n"
  let rules = @sievepath.RuleSet::from_gitignore(text).unwrap()
  assert_eq(rules.is_ignored("one/a.log"), Ok(true))
  assert_eq(rules.is_ignored("one/测.log"), Ok(false))
  assert_eq(rules.is_ignored("two/é.log"), Ok(true))
  assert_eq(rules.is_ignored("three/测.log"), Ok(true))
  assert_eq(rules.is_ignored("four/🦊.log"), Ok(true))
  assert_eq(@sievepath.glob_match("one/?.log", "one/测.log"), Ok(true))
  let flat = @sievepath.RuleSet::from_gitignore(
    text,
    options=@sievepath.EvalOptions::new(prune_ignored_dirs=false),
  ).unwrap()
  assert_eq(flat.is_ignored("one/测.log"), Ok(true))
}

///|
test "Git byte classes keep literal Unicode patterns and explanation readable" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "single/[é].log\ndouble/[é][é].log\n否定/[!0-9][!0-9].log\n日志/测?.tmp\n",
  ).unwrap()
  assert_eq(rules.is_ignored("single/é.log"), Ok(false))
  assert_eq(rules.is_ignored("double/é.log"), Ok(true))
  assert_eq(rules.is_ignored("否定/é.log"), Ok(true))
  assert_eq(rules.is_ignored("否定/15.log"), Ok(false))
  assert_eq(rules.is_ignored("日志/测a.tmp"), Ok(true))
  assert_eq(rules.is_ignored("日志/测é.tmp"), Ok(false))
  let decision = rules.explain("日志/测a.tmp").unwrap()
  assert_eq(decision.effective_rule().unwrap().raw_line, "日志/测?.tmp")
  assert_eq(rules.rules[3].normalized_pattern, "/日志/测?.tmp")
}

///|
test "POSIX path options preserve backslashes in entries and rule scopes" {
  let options = @sievepath.EvalOptions::default().with_posix_paths()
  let root = @sievepath.RuleFileInput::new(
    ".gitignore", "", "box/item.txt\nliteral\\\\drop.txt\nscope\\\\part/*\nscope/part/keep.txt\n",
  )
  let child = @sievepath.RuleFileInput::new(
    "scope\\part/.gitignore", "scope\\part", "!keep.txt\n",
  )
  let rules = @sievepath.RuleSet::from_files([root, child], options~).unwrap()
  assert_eq(rules.is_ignored("box\\item.txt"), Ok(false))
  assert_eq(rules.is_ignored("box/item.txt"), Ok(true))
  assert_eq(rules.is_ignored("literal\\drop.txt"), Ok(true))
  assert_eq(rules.is_ignored("literal/drop.txt"), Ok(false))
  assert_eq(rules.is_ignored("scope/part/keep.txt"), Ok(true))
  let detail = rules.explain_detailed("scope\\part/keep.txt").unwrap()
  assert_eq(detail.decision.verdict, @sievepath.Included)
  assert_eq(detail.decision.path, "scope\\part/keep.txt")
  assert_eq(detail.decision.effective_rule().unwrap().scope_dir, "scope\\part")
  let tail = rules.filter_paths(["tail\\"])
  assert_eq(tail.included[0].path, "tail\\")
  assert_false(tail.included[0].is_dir)
  assert_eq(rules.is_ignored("scope\\../keep.txt"), Ok(false))
  assert_eq(
    rules.is_ignored("../scope\\part"),
    Err(@sievepath.ParentEscape("../scope\\part")),
  )
  assert_eq(@sievepath.glob_match("box/item.txt", "box\\item.txt"), Ok(true))
}

///|
test "batch pruning agrees with individual decisions and owns each trace" {
  let entries = [
    @sievepath.PathEntry::new("cache/deep/one.txt"),
    @sievepath.PathEntry::new("cache/deep/two.txt"),
    @sievepath.PathEntry::new("cache", is_dir=true),
    @sievepath.PathEntry::new("CACHE/deep/one.txt"),
    @sievepath.PathEntry::new("cache/deep/one.txt"),
    @sievepath.PathEntry::new("modules/🦊/keep.log"),
    @sievepath.PathEntry::new("modules/🦊/drop.log"),
    @sievepath.PathEntry::new("modules/🦊/"),
    @sievepath.PathEntry::new("literal\\name/keep.log"),
    @sievepath.PathEntry::new("../bad"),
  ]
  let root = @sievepath.RuleFileInput::new(
    ".gitignore", "", "cache/\n!cache/\ncache/\n*.log\n",
  )
  let nested = @sievepath.RuleFileInput::new(
    "modules/🦊/.gitignore", "modules/🦊", "!keep.log\n",
  )
  let literal = @sievepath.RuleFileInput::new(
    "literal\\name/.gitignore", "literal\\name", "!keep.log\n",
  )
  for prune in [true, false] {
    let options = @sievepath.EvalOptions::new(
      prune_ignored_dirs=prune,
      case_sensitive=false,
    ).with_posix_paths()
    let rules = @sievepath.RuleSet::from_files(
      [root, nested, literal],
      options~,
    ).unwrap()
    let report = rules.filter_entries(entries)
    let included = []
    let ignored = []
    let invalid = []
    for entry in entries {
      match rules.explain(entry.path, is_dir=entry.is_dir) {
        Ok(decision) =>
          if decision.verdict == @sievepath.Included {
            included.push(decision)
          } else {
            ignored.push(decision)
          }
        Err(err) => invalid.push((entry.path, err))
      }
    }
    assert_eq(report.included, included)
    assert_eq(report.ignored, ignored)
    assert_eq(report.invalid_paths, invalid)
    assert_eq(report.ignored[0].trace.length(), if prune { 3 } else { 2 })
    report.ignored[0].trace.clear()
    assert_eq(report.ignored[1].trace, ignored[1].trace)
    assert_eq(report.ignored[2].trace, ignored[2].trace)
    assert_eq(rules.filter_entries(entries).ignored, ignored)
  }
}

///|
test "Git whole star runs span directories without changing flat or generic matching" {
  let paths = ["a/y", "a/i/y", "a/i/j/y"]
  let baseline = @sievepath.RuleSet::from_gitignore("a/**/y").unwrap()
  for stars in ["***", "****", "***************"] {
    let pattern = "a/" + stars + "/y"
    let rules = @sievepath.RuleSet::from_gitignore(pattern).unwrap()
    let flat = @sievepath.RuleSet::from_gitignore(
      pattern,
      options=@sievepath.EvalOptions::new(prune_ignored_dirs=false),
    ).unwrap()
    for i, path in paths {
      assert_eq(rules.is_ignored(path), Ok(true))
      assert_eq(flat.is_ignored(path), Ok(i == 1))
      assert_eq(@sievepath.glob_match(pattern, path), Ok(i == 1))
      let detail = rules.explain_detailed(path).unwrap()
      assert_eq(detail.decision.effective_rule().unwrap().raw_line, pattern)
    }
    assert_false(
      @sievepath.compare_rulesets_paths(baseline, rules, paths).has_changes(),
    )
  }
}

///|
test "Git star runs respect escaped stars, mixed segments and escaped separators" {
  let literal = @sievepath.RuleSet::from_gitignore("a/\\***/y").unwrap()
  assert_eq(literal.is_ignored("a/*x/y"), Ok(true))
  assert_eq(literal.is_ignored("a/x/y"), Ok(false))
  assert_eq(literal.is_ignored("a/*x/i/y"), Ok(false))
  let mixed = @sievepath.RuleSet::from_gitignore("a/i***/y").unwrap()
  assert_eq(mixed.is_ignored("a/item/y"), Ok(true))
  assert_eq(mixed.is_ignored("a/item/j/y"), Ok(false))
  for pattern in ["a/**\\/y", "a/***\\/y"] {
    let rules = @sievepath.RuleSet::from_gitignore(pattern).unwrap()
    assert_eq(rules.is_ignored("a/y"), Ok(false))
    assert_eq(rules.is_ignored("a/i/y"), Ok(true))
    assert_eq(rules.is_ignored("a/i/j/y"), Ok(true))
  }
}

///|
test "Git slash in a character class anchors without splitting the class" {
  for pattern in ["[a/].txt", "[a\\/].txt", "[!/]*.txt", "[^/]*.txt"] {
    let rules = @sievepath.RuleSet::from_gitignore(pattern, scope_dir="src").unwrap()
    assert_eq(rules.is_ignored("src/a.txt"), Ok(true))
    assert_eq(rules.is_ignored("src/sub/a.txt"), Ok(false))
    assert_eq(rules.is_ignored("a.txt"), Ok(false))
    assert_eq(@sievepath.glob_match(pattern, "sub/a.txt"), Ok(true))
  }
}

///|
test "Git tabs remain literal after BOM and CRLF and update cached ids" {
  let cache = @sievepath.RuleCache::new()
  let late = @sievepath.RuleFileInput::new("z/.gitignore", "z", "*.log")
  ignore(cache.refresh([late]).unwrap())
  let files = [
    @sievepath.RuleFileInput::new("rules", "", "\u{FEFF}\t  \r\n  \r\n \t\r\n"),
    late,
  ]
  let stats = cache.refresh(files).unwrap()
  assert_eq(stats.reused_files, 1)
  assert_eq(stats.rule_count, 3)
  let full = @sievepath.RuleSet::from_files(files).unwrap()
  assert_eq(full.is_ignored("\t"), Ok(true))
  assert_eq(full.is_ignored(" \t"), Ok(true))
  assert_eq(full.is_ignored("  "), Ok(false))
  let result = cache.explain_detailed("z/a.log").unwrap()
  assert_eq(result.decision.trace[0].rule_id, 3)
  assert_eq(result, @sievepath.explain_from_files(files, "z/a.log").unwrap())
  assert_eq(cache.snapshot(), full)
}
