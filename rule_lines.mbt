///|
// LF alone ends a line. Keep CR in source evidence, remove just one initial
// BOM, and discard comment bodies even when a single comment spans many reads.
fn[E] visit_streamed_rule_lines(
  read : ((String) -> Unit) -> Result[Unit, E],
  visit : (Int32, StringView) -> Unit,
) -> Result[Unit, E] {
  let pending = StringBuilder()
  let mut line_number = 1
  let mut initial = true
  let mut comment = false
  let outcome = read(chunk => {
    if chunk.is_empty() {
      return
    }
    let mut tail = chunk[:]
    if initial {
      initial = false
      tail = tail.strip_prefix("\u{FEFF}").unwrap_or(tail)
    }
    while tail.split_once("\n") is Some((line, rest)) {
      if comment {
        comment = false
      } else if pending.is_empty() {
        visit(line_number, line)
      } else {
        pending.write_view(line)
        visit(line_number, pending.to_string()[:])
        pending.reset()
      }
      line_number += 1
      tail = rest
    }
    if !comment && !tail.is_empty() {
      if pending.is_empty() && tail.has_prefix("#") {
        comment = true
      } else {
        pending.write_view(tail)
      }
    }
  })
  if outcome is Ok(_) && !pending.is_empty() {
    visit(line_number, pending.to_string()[:])
  }
  outcome
}
