///|
test "explain records full override chain and effective rule" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "*.log\n!important.log\n*.log\n",
  ).unwrap()

  let d = rules.explain("logs/important.log").unwrap()
  assert_eq(d.verdict, @sievepath.Ignored)
  assert_eq(d.trace.length(), 3)
  assert_true(d.trace[0].superseded)
  assert_true(d.trace[1].superseded)
  assert_false(d.trace[2].superseded)
  assert_eq(d.effective_rule().unwrap().line, 3)

  let default_d = rules.explain("src/app.mbt").unwrap()
  assert_eq(default_d.verdict, @sievepath.Included)
  assert_eq(default_d.reason, @sievepath.DefaultIncluded)
  assert_eq(default_d.effective_rule(), None)
}

///|
test "explain_detailed surfaces negations blocked by ignored parent directories" {
  let rules = @sievepath.RuleSet::from_gitignore(
    "build/\n!build/release/keep.wasm\n",
  ).unwrap()

  let detail = rules.explain_detailed("build/release/keep.wasm").unwrap()
  assert_eq(detail.decision.verdict, @sievepath.Ignored)
  match detail.decision.reason {
    @sievepath.BlockedByIgnoredParent(parent, _, src) => {
      assert_eq(parent, "build")
      assert_eq(src.line, 1)
    }
    _ => fail("expected BlockedByIgnoredParent reason")
  }
  assert_eq(detail.blocked_negations.length(), 1)
  assert_eq(detail.blocked_negations[0].source.line, 2)
}

///|
test "scoped explanation counts valid sibling rules in global order" {
  let files = [
    @sievepath.RuleFileInput::new("a/deep/rules", "a/deep", "*.log\n"),
    @sievepath.RuleFileInput::new(
      "a/rules",
      "a",
      "\u{FEFF}# comment\r\n \t\r\n*.tmp\r\n[[:unknown:]]\r\n" +
      "[z-a]\r\n[é-ê].txt\r\n!\r\n\\#literal\r\nbad\\\r\n",
    ),
    @sievepath.RuleFileInput::new("z/first", "z", "!keep.log\n"),
    @sievepath.RuleFileInput::new("b/rules", "b", "[[:digit:]].tmp\n"),
    @sievepath.RuleFileInput::new("root/rules", "", "*.log\n"),
    @sievepath.RuleFileInput::new("z/last", "z", "keep.log\n"),
    @sievepath.RuleFileInput::new("late/rules", "late", "*.bak\n"),
  ]
  let target = "z/keep.log"
  let full = @sievepath.RuleSet::from_files(files)
    .unwrap()
    .explain_detailed(target)
    .unwrap()
  let scoped = @sievepath.explain_from_files(files, target).unwrap()
  assert_eq(scoped, full)
  assert_eq(scoped.to_json_string(), full.to_json_string())
  assert_eq(
    scoped.decision.trace.map(step => step.rule_id), // Git counts the literal space + tab on line 2 as a valid rule.
    [1, 7, 9],
  )
  assert_eq(scoped.decision.effective_rule().unwrap().file, "z/last")
}

///|
test "scoped explanation preserves strict POSIX scopes in Git and flat modes" {
  let files = [
    @sievepath.RuleFileInput::new("root", "", "pack\\\\set/\n"),
    @sievepath.RuleFileInput::new("unrelated", "pack", "*.txt\n"),
    @sievepath.RuleFileInput::new("literal", "pack\\set", "!KEEP.txt\n"),
    @sievepath.RuleFileInput::new("deeper", "pack\\set/keep.txt", "!keep.txt\n"),
  ]
  let target = "PACK\\SET/keep.txt"
  for prune in [true, false] {
    let options = @sievepath.EvalOptions::new(
      prune_ignored_dirs=prune,
      case_sensitive=false,
    ).with_posix_paths()
    let rules = @sievepath.RuleSet::from_files(files, options~).unwrap()
    let scoped = @sievepath.explain_from_files(files, target, options~).unwrap()
    assert_eq(scoped, rules.explain_detailed(target).unwrap())
    if prune {
      assert_eq(scoped.decision.trace.map(step => step.rule_id), [1])
      assert_eq(scoped.blocked_negations.map(rule => rule.id), [3])
    } else {
      assert_eq(scoped.decision.trace.map(step => step.rule_id), [1, 3])
      assert_eq(scoped.decision.verdict, @sievepath.Included)
    }
    let scope = "PACK\\SET"
    let directory = @sievepath.explain_from_files(
      files,
      scope,
      is_dir=true,
      options~,
    ).unwrap()
    assert_eq(directory, rules.explain_detailed(scope, is_dir=true).unwrap())
    assert_eq(directory.decision.trace.map(step => step.rule_id), [1])
  }
}

///|
test "scoped explanation validates every scope before the target" {
  let invalid = [
    @sievepath.RuleFileInput::new("root", "", "*.log\n"),
    @sievepath.RuleFileInput::new("bad", "../outside", "# no active rules\n"),
  ]
  match @sievepath.explain_from_files(invalid, "../target") {
    Err(@sievepath.InvalidScope(@sievepath.ParentEscape(path))) =>
      assert_eq(path, "../outside")
    _ => fail("scope error must precede target error")
  }
  match @sievepath.explain_from_files([invalid[0]], "../target") {
    Err(@sievepath.InvalidTarget(@sievepath.ParentEscape(path))) =>
      assert_eq(path, "../target")
    _ => fail("expected an invalid target error")
  }
}

///|
test "filter_paths separates included, ignored, and invalid entries" {
  let rules = @sievepath.RuleSet::from_gitignore("*.tmp\ndist/\n!keep.tmp\n").unwrap()

  let report = rules.filter_paths([
    "src/lib.mbt", "a.tmp", "keep.tmp", "dist/bundle.js", "../escape.txt",
  ])
  assert_eq(report.included.length(), 2)
  assert_eq(report.included[0].path, "src/lib.mbt")
  assert_eq(report.included[1].path, "keep.tmp")
  assert_eq(report.ignored.length(), 2)
  assert_eq(report.ignored[0].path, "a.tmp")
  assert_eq(report.ignored[1].path, "dist/bundle.js")
  assert_eq(report.invalid_paths.length(), 1)
  assert_eq(report.invalid_paths[0].0, "../escape.txt")
}

///|
test "reader preserves input read order and assigns IDs in scope order" {
  let files = [
    @sievepath.RuleFileInput::new(".gitignore", "", "blocked/\n"),
    @sievepath.RuleFileInput::new("a/deep/.gitignore", "a/deep", "*.bak\n"),
    @sievepath.RuleFileInput::new("blocked/.gitignore", "blocked", "!*.log\n"),
    @sievepath.RuleFileInput::new("z/.gitignore", "z", "# note\n[\n*.tmp\n"),
  ]
  let locations = files.map(file => {
    @sievepath.RuleFileLocation::new(file.file, file.scope_dir)
  })
  let read_order = []
  let streamed = @sievepath.explain_from_reader(locations, "blocked/demo.log", read=index => {
    read_order.push(index)
    (Ok(files[index].content) : Result[String, String])
  }).unwrap()
  let expected = @sievepath.RuleSet::from_files(files)
    .unwrap()
    .explain_detailed("blocked/demo.log")
    .unwrap()
  assert_eq(read_order, [0, 1, 2, 3])
  assert_eq(streamed.to_json_string(), expected.to_json_string())
  assert_eq(streamed.blocked_negations[0].id, 2)
}

///|
test "reader error takes precedence over invalid scope and target" {
  let files = [
    @sievepath.RuleFileLocation::new("a/.gitignore", "../../a"),
    @sievepath.RuleFileLocation::new("z/.gitignore", "z"),
    @sievepath.RuleFileLocation::new("zz/.gitignore", "zz"),
  ]
  let read_order = []
  let result = @sievepath.explain_from_reader(files, "../outside", read=index => {
    read_order.push(index)
    if index == 1 {
      Err("read failed")
    } else {
      Ok("")
    }
  })
  assert_eq(read_order, [0, 1])
  assert_eq(result, Err(@sievepath.RuleReadFailed(1, "read failed")))
}

///|
test "decoded rule chunks preserve rule bytes, line numbers, and drain order" {
  let locations = [
    @sievepath.RuleFileLocation::new(".gitignore", ""),
    @sievepath.RuleFileLocation::new("a/.gitignore", "a"),
    @sievepath.RuleFileLocation::new("dist/.gitignore", "dist"),
    @sievepath.RuleFileLocation::new("z/.gitignore", "z"),
  ]
  let chunks = [
    ["", "\u{FEFF}*.l", "og\r", "\ndist/", "\r", "\n"],
    ["#comment\n[\n", "*.tmp"],
    ["\u{FEFF}!样", "例.log\r", "\n\n", "!\u{FEFF}keep.log"],
    ["*.log\n"],
  ]
  let reads : Array[(Int32, Bool)] = []
  let streamed = @sievepath.explain_from_chunks(locations, "dist/样例.log", read=(
    index,
    sink,
  ) => {
    reads.push((index, sink is Some(_)))
    if sink is Some(emit) {
      for text in chunks[index] {
        emit(text)
      }
    }
    (Ok(()) : Result[Unit, String])
  }).unwrap()
  let files = []
  for i, location in locations.iter2() {
    files.push(
      @sievepath.RuleFileInput::new(
        location.file,
        location.scope_dir,
        chunks[i].join(""),
      ),
    )
  }
  let expected = @sievepath.explain_from_files(files, "dist/样例.log").unwrap()
  assert_eq(reads, [(0, true), (1, true), (2, true), (3, false)])
  assert_eq(streamed.to_json_string(), expected.to_json_string())
  assert_eq(streamed.blocked_negations[0].id, 4)
  assert_eq(streamed.blocked_negations[0].source.raw_line, "!样例.log\r")
}

///|
test "single path keeps ancestor and blocked hits with full rule numbering" {
  let target = "build/deep/keep.log"
  let files = [
    @sievepath.RuleFileInput::new(
      "build/deep/.gitignore", "build/deep", "another/\n!keep.log",
    ),
    @sievepath.RuleFileInput::new(
      ".gitignore", "", "vendor/\nbuild/\n[z-a]\n!build/\nscratch?.tmp\n*.log\n[\n!keep.log\noutput.bin\n",
    ),
    @sievepath.RuleFileInput::new(
      "build/.gitignore", "build", "# comment\nother.tmp\ndeep/\nbad[\n!deep/keep.log\ntemporary/\ndeep/",
    ),
  ]
  let locations = files.map(file => {
    @sievepath.RuleFileLocation::new(file.file, file.scope_dir)
  })
  for prune in [true, false] {
    let options = @sievepath.EvalOptions::new(prune_ignored_dirs=prune)
    let expected = @sievepath.RuleSet::from_files(files, options~)
      .unwrap()
      .explain_detailed(target)
      .unwrap()
    let direct = @sievepath.explain_from_files(files, target, options~).unwrap()
    let streamed = @sievepath.explain_from_chunks(locations, target, options~, read=(
      index,
      sink,
    ) => {
      if sink is Some(emit) {
        let parts = files[index].content.split("\n")
        if parts.next() is Some(first) {
          emit(first.to_owned())
        }
        for part in parts {
          emit("\n")
          emit(part.to_owned())
        }
      }
      (Ok(()) : Result[Unit, String])
    }).unwrap()
    assert_eq(direct, expected)
    assert_eq(streamed, expected)
    assert_eq(streamed.to_json_string(), expected.to_json_string())

    let trace = streamed.decision.trace
    if prune {
      match streamed.decision.reason {
        @sievepath.BlockedByIgnoredParent(parent, id, source) => {
          assert_eq(parent, "build/deep")
          assert_eq(id, 12)
          assert_eq(source.file, "build/.gitignore")
          assert_eq(source.line, 7)
        }
        _ => fail("expected the nearer ancestor to block the target")
      }
      assert_eq(trace.map(step => step.rule_id), [9, 12])
      assert_eq(trace.map(step => step.superseded), [true, false])
      assert_eq(streamed.blocked_negations.map(rule => rule.id), [6, 10, 14])
      assert_eq(streamed.blocked_negations.map(rule => rule.source.line), [
        8, 5, 2,
      ])
    } else {
      assert_eq(trace.map(step => step.rule_id), [2, 5, 6, 9, 10, 12, 14])
      assert_eq(trace[0].matched_target, "build")
      assert_eq(trace[3].matched_target, "build/deep")
      assert_eq(streamed.decision.verdict, @sievepath.Included)
      assert_true(streamed.blocked_negations.is_empty())
    }
  }
}
