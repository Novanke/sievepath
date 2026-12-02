///|
/// 场景 1：多层级联规则过滤与目录剪枝（适合构建工具、静态分析器、代码索引器）。
fn main {
  let root_ignore = @sieve.RuleFileInput::new(
    ".gitignore", "", "*.log\nnode_modules/\ndist/\n*.generated.ts\n",
  )
  let web_ignore = @sieve.RuleFileInput::new(
    "packages/web/.gitignore", "packages/web", "!*.generated.ts\n.env.local\n",
  )
  let rules = @sieve.RuleSet::from_files([root_ignore, web_ignore]).unwrap()

  println("=== Directory Pruning Check ===")
  for dir in ["src", "node_modules", "packages/web", "dist"] {
    let enter = rules.should_enter_dir(dir).unwrap()
    println("enter " + dir + ": " + enter.to_string())
  }

  let report = rules.filter_paths([
    "src/main.mbt", "packages/api/client.generated.ts", "packages/web/routes.generated.ts",
    "packages/web/.env.local", "node_modules/pkg/index.js", "dist/app.wasm",
  ])
  println("\n=== Filtered Paths ===")
  println(
    "included=" +
    report.included.length().to_string() +
    " ignored=" +
    report.ignored.length().to_string(),
  )
  for item in report.included {
    println("  [+] " + item.path)
  }
  for item in report.ignored {
    println("  [-] " + item.path)
  }
}
