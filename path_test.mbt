///|
test "normalize_path handles cross-platform separators, dots, and trailing slash" {
  let p1 = @sievepath.normalize_path("./src\\core//engine.mbt").unwrap()
  assert_eq(p1.canonical, "src/core/engine.mbt")
  assert_eq(p1.segments, ["src", "core", "engine.mbt"])
  assert_false(p1.is_dir)

  let p2 = @sievepath.normalize_path("packages/web/dist/").unwrap()
  assert_eq(p2.canonical, "packages/web/dist")
  assert_true(p2.is_dir)

  let p3 = @sievepath.normalize_path("a/b/../c/./file.txt").unwrap()
  assert_eq(p3.canonical, "a/c/file.txt")

  let p4 = @sievepath.normalize_path("资料//🦊\\./样例.txt").unwrap()
  assert_eq(p4.segments, ["资料", "🦊", "样例.txt"])
  assert_eq(p4.canonical, "资料/🦊/样例.txt")
}

///|
test "normalize_path rejects empty, root-only, null-byte, and escaping paths" {
  assert_eq(@sievepath.normalize_path(""), Err(@sievepath.EmptyPath))
  assert_eq(@sievepath.normalize_path("./"), Err(@sievepath.EmptyPath))
  assert_eq(@sievepath.normalize_path("a\u{0000}b"), Err(@sievepath.NullByte))
  assert_eq(
    @sievepath.normalize_path("../a\u{0000}b"),
    Err(@sievepath.NullByte),
  )
  assert_eq(
    @sievepath.normalize_path("../secret.env"),
    Err(@sievepath.ParentEscape("../secret.env")),
  )
  assert_eq(
    @sievepath.normalize_path("a/../../outside"),
    Err(@sievepath.ParentEscape("a/../../outside")),
  )
}

///|
test "normalize_scope_dir allows repository root and nested directories" {
  assert_eq(@sievepath.normalize_scope_dir(""), Ok([]))
  assert_eq(@sievepath.normalize_scope_dir("./"), Ok([]))
  assert_eq(
    @sievepath.normalize_scope_dir("apps\\frontend/"),
    Ok(["apps", "frontend"]),
  )
  assert_eq(
    @sievepath.normalize_scope_dir("../bad"),
    Err(@sievepath.ParentEscape("../bad")),
  )
}

///|
test "ancestors and relative_to preserve hierarchy and case options" {
  let p = @sievepath.normalize_path("apps/web/dist/index.js").unwrap()
  let ancestors = p.ancestors()
  assert_eq(ancestors.length(), 3)
  assert_eq(ancestors[0].canonical, "apps")
  assert_eq(ancestors[1].canonical, "apps/web")
  assert_eq(ancestors[2].canonical, "apps/web/dist")
  assert_true(ancestors[2].is_dir)

  let rel = p.relative_to(["apps", "web"]).unwrap()
  assert_eq(rel.canonical, "dist/index.js")
  assert_false(rel.is_dir)

  // 作用域目录本身不属于该作用域内部子路径
  let scope_self = @sievepath.normalize_path("apps/web", is_dir=true).unwrap()
  assert_eq(scope_self.relative_to(["apps", "web"]), None)

  // 大小写不敏感匹配
  assert_eq(p.relative_to(["APPS", "WEB"], case_sensitive=true), None)
  let ci_rel = p.relative_to(["APPS", "WEB"], case_sensitive=false).unwrap()
  assert_eq(ci_rel.canonical, "dist/index.js")
}
