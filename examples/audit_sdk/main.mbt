///|
/// 场景 2：CI 静态规则审计与疑难路径归因追踪（定位不可达否定规则、遮蔽规则与跨平台写法）。
fn main {
  let raw_rules =
    #|# 常见误区：直接忽略 dist/ 后再尝试反选子文件
    #|dist/
    #|!dist/release/sievepath.wasm
    #|*.tmp
    #|*.tmp
    #|artifacts\report.txt
  let rules = @sieve.RuleSet::from_gitignore(raw_rules).unwrap()

  println("=== Static Audit Report ===")
  let audit = rules.audit()
  println(audit.to_text())

  println("\n=== Path Decision Explain ===")
  let detail = rules.explain_detailed("dist/release/sievepath.wasm").unwrap()
  println(detail.to_text())
}
