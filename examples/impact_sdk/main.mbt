///|
/// 场景 3：修改发布或容器忽略规则前的变更影响评估（量化新增忽略与重新纳入项）。
fn main {
  let before = @sieve.RuleSet::from_gitignore(
    "dist/\n*.log\n",
    file=".gitignore.old",
  ).unwrap()
  let after = @sieve.RuleSet::from_gitignore(
    "dist/*\n!dist/manifest.json\n*.log\n*.snap\n",
    file=".gitignore.new",
  ).unwrap()

  let repo_paths = [
    "moon.mod", "src/engine.mbt", "dist/bundle.js", "dist/manifest.json", "tests/output.snap",
    "debug.log",
  ]
  let impact = @sieve.compare_rulesets_paths(before, after, repo_paths)
  println("=== Git Pruning Rule Impact ===")
  println(impact.to_text())
  println("\nJSON summary:")
  println(impact.to_json_string())

  // 同时展示扁平模式（.dockerignore 风格）：忽略目录后仍可直接放行子文件
  let docker_opts = @sieve.EvalOptions::new(prune_ignored_dirs=false)
  let docker_rules = @sieve.RuleSet::from_gitignore(
    "dist/\n!dist/manifest.json\n",
    file=".dockerignore",
    options=docker_opts,
  ).unwrap()
  let docker_explain = docker_rules
    .explain_detailed("dist/manifest.json")
    .unwrap()
  println("\n=== Flat (.dockerignore) Mode ===")
  println(docker_explain.to_text())

  // Fail a release check when a protected path changes in the wrong direction.
  let policy = @sieve.ImpactGuard::new(deny_include=["dist/*.json"], deny_ignore=[
    "tests/*.snap",
  ]).unwrap()
  let risks = policy.check(impact).unwrap()
  guard risks.length() == 2 else { abort("expected two protected changes") }
  for risk in risks {
    println(risk.to_text())
  }
}
