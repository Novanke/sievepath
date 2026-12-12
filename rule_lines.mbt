///|
/// 接收已解码的文本块。只按 LF 分行，保留原始 CR 以供解释输出。
fn[E] visit_streamed_rule_lines(
  read : ((String) -> Unit) -> Result[Unit, E],
  visit : (Int32, StringView) -> Unit,
) -> Result[Unit, E] {
  let pending = StringBuilder()
  let mut line_number = 0
  fn visit_line(line : StringView) -> Unit {
    line_number += 1
    let raw = if line_number == 1 {
      line.strip_prefix("\u{FEFF}").unwrap_or(line)
    } else {
      line
    }
    visit(line_number, raw)
  }
  let outcome = read(chunk => {
    let mut tail = chunk[:]
    while tail.split_once("\n") is Some((line, rest)) {
      if pending.is_empty() {
        visit_line(line)
      } else {
        pending.write_view(line)
        visit_line(pending.to_string()[:])
        pending.reset()
      }
      tail = rest
    }
    pending.write_view(tail)
  })
  if outcome is Ok(_) && !pending.is_empty() {
    visit_line(pending.to_string()[:])
  }
  outcome
}
