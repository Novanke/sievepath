///|
test "offline report keeps paths and rule sources in escaped, bounded text nodes" {
  assert_eq(
    review_text("<&>\"'\n\r\t\u{202e}\u{0}"),
    "&lt;&amp;&gt;&quot;&#39;\\n\\r\\t\\u{202e}\\u{0}",
  )
  let input = StringBuilder()
  for _ in 0..<512 {
    input.write_char('🪨')
  }
  let full = input.to_string()
  assert_eq(review_text(full), full)
  assert_eq(review_text(full + "x"), full + "… [已截短]")
  let rules = @sieve.RuleSet::from_gitignore(
    "# comment\n<bad>/\n!<bad>/secret\n",
    file="</code><script>",
  ).unwrap()
  let policy = @sieve.ManifestPolicy::new(required=["<bad>/secret"], forbidden=[
    "*.key",
  ]).unwrap()
  let check = policy
    .verify_explained(rules, [
      @sieve.PathEntry::new("<bad>/secret"),
      @sieve.PathEntry::new("a&b.key"),
    ])
    .unwrap()
  let panel = review_panel(
    check.report.summary,
    check.missing_details,
    check.report.forbidden,
    strict=false,
    extra="",
  )
  assert_false(panel.contains("<script>"))
  assert_true(panel.contains("&lt;/code&gt;&lt;script&gt; · 第 2 行"))
  assert_true(panel.contains("&lt;bad&gt;/secret"))
  assert_true(panel.contains("父目录被忽略"))
  assert_true(panel.contains("a&amp;b.key"))
}

///|
test "HTML output cannot replace a file or become part of its own scan" {
  let dir = make_scoped_diff_fixture()
  defer remove_scoped_diff_fixture(dir)
  let name = dir + "/review.html"
  assert_true(save_review(name, "bad", dir).contains("outside"))
  assert_eq(save_review(name, "original", ""), "")
  assert_true(save_review(name, "changed", "").contains("already exists"))
  assert_eq(read_text_file(name).unwrap(), "original")
  let base = ["verify", "--policy", "unused", "--html"]
  assert_eq(
    cli_failure(prepare_verify(base + ["--json"])),
    "missing value for --html",
  )
  assert_eq(
    cli_failure(prepare_verify(base + ["wrong.json"])),
    "--html expects a new .html file",
  )
  assert_eq(
    cli_failure(prepare_verify(base + [name, "--html", name])),
    "duplicate argument: --html",
  )
}

///|
test "demo computes the same three changes for text and offline evidence" {
  let (report, page) = demo_report()
  assert_true(
    report.contains("FAIL included=7 ignored=5 missing=1 forbidden=2"),
  )
  assert_true(
    report.contains("PASS included=6 ignored=6 missing=0 forbidden=0"),
  )
  assert_true(page.contains("12 个文件，9 个判定未变"))
  assert_true(page.contains("dist/app.js</code></td><td>忽略</td><td>纳入"))
  for name in [".env", "config/prod.key"] {
    assert_true(page.contains(name + "</code></td><td>纳入</td><td>忽略"))
  }
  assert_true(page.contains("default-src 'none'"))
  assert_false(page.contains("script src="))
  let context = review_context(
    "user/<repo>",
    "private/policy.json",
    ".gitignore",
    "private/rules.txt",
    cli_eval_options(true, true),
  )
  assert_false(context.contains("private/"))
  assert_true(context.contains("&lt;repo&gt;"))
  assert_true(context.contains("扁平反选"))
  assert_true(context.contains("忽略大小写"))
}
