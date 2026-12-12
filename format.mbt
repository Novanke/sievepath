///|
/// 将单个十六进制半字节（0..15）转换为小写十六进制字符。
fn hex_nibble(n : Int32) -> Char {
  if n < 10 {
    Int32::unsafe_to_char('0'.to_int() + n)
  } else {
    Int32::unsafe_to_char('a'.to_int() + (n - 10))
  }
}

///|
/// 将字符串按 RFC 8259 转义为 JSON 字符串字面量（含首尾双引号）。
fn write_json_string(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  let view = s[:]
  let mut start = 0
  for index in 0..<view.length() {
    let code = view[index].to_int()
    if code >= 0x20 && code != 0x22 && code != 0x5c {
      continue
    }
    if start < index {
      buf.write_view(s.exact_view(start~, end=index))
    }
    match code {
      0x22 => buf.write_string("\\\"")
      0x5c => buf.write_string("\\\\")
      0x0a => buf.write_string("\\n")
      0x0d => buf.write_string("\\r")
      0x09 => buf.write_string("\\t")
      _ => {
        buf.write_string("\\u00")
        buf.write_char(hex_nibble((code >> 4) & 0xf))
        buf.write_char(hex_nibble(code & 0xf))
      }
    }
    start = index + 1
  }
  if start == 0 {
    buf.write_string(s)
  } else if start < view.length() {
    buf.write_view(s.exact_view(start~))
  }
  buf.write_char('"')
}

///|
fn write_json_bool(buf : StringBuilder, v : Bool) -> Unit {
  buf.write_string(if v { "true" } else { "false" })
}

///|
fn verdict_label(v : Verdict) -> String {
  match v {
    Included => "included"
    Ignored => "ignored"
  }
}

///|
fn action_label(a : RuleAction) -> String {
  match a {
    Ignore => "ignore"
    Include => "include"
  }
}

///|
fn severity_label(s : AuditSeverity) -> String {
  match s {
    Error => "error"
    Warning => "warning"
    Info => "info"
  }
}

///|
fn audit_kind_label(k : AuditKind) -> String {
  match k {
    SyntaxError => "syntax_error"
    UnreachableNegation => "unreachable_negation"
    ShadowedRule => "shadowed_rule"
    DuplicateRule => "duplicate_rule"
    RedundantNegation => "redundant_negation"
    BroadWildcard => "broad_wildcard"
    BackslashPathSeparator => "backslash_path_separator"
  }
}

///|
fn write_rule_source_json(buf : StringBuilder, src : RuleSource) -> Unit {
  buf.write_string("{\"file\":")
  write_json_string(buf, src.file)
  buf.write_string(",\"scope_dir\":")
  write_json_string(buf, src.scope_dir)
  buf.write_string(",\"line\":")
  buf.write_string(src.line.to_string())
  buf.write_string(",\"raw_line\":")
  write_json_string(buf, src.raw_line)
  buf.write_char('}')
}

///|
fn write_reason_json(buf : StringBuilder, reason : DecisionReason) -> Unit {
  match reason {
    DefaultIncluded => buf.write_string("{\"kind\":\"default_included\"}")
    MatchedRule(rid, src, act) => {
      buf.write_string("{\"kind\":\"matched_rule\",\"rule_id\":")
      buf.write_string(rid.to_string())
      buf.write_string(",\"action\":")
      write_json_string(buf, action_label(act))
      buf.write_string(",\"source\":")
      write_rule_source_json(buf, src)
      buf.write_char('}')
    }
    BlockedByIgnoredParent(parent, rid, src) => {
      buf.write_string("{\"kind\":\"blocked_by_ignored_parent\",\"parent\":")
      write_json_string(buf, parent)
      buf.write_string(",\"rule_id\":")
      buf.write_string(rid.to_string())
      buf.write_string(",\"source\":")
      write_rule_source_json(buf, src)
      buf.write_char('}')
    }
  }
}

///|
fn write_decision_json(buf : StringBuilder, d : PathDecision) -> Unit {
  buf.write_string("{\"path\":")
  write_json_string(buf, d.path)
  buf.write_string(",\"is_dir\":")
  write_json_bool(buf, d.is_dir)
  buf.write_string(",\"verdict\":")
  write_json_string(buf, verdict_label(d.verdict))
  buf.write_string(",\"reason\":")
  write_reason_json(buf, d.reason)
  buf.write_string(",\"trace\":[")
  for i = 0; i < d.trace.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let step = d.trace[i]
    buf.write_string("{\"rule_id\":")
    buf.write_string(step.rule_id.to_string())
    buf.write_string(",\"action\":")
    write_json_string(buf, action_label(step.action))
    buf.write_string(",\"matched_target\":")
    write_json_string(buf, step.matched_target)
    buf.write_string(",\"superseded\":")
    write_json_bool(buf, step.superseded)
    buf.write_string(",\"source\":")
    write_rule_source_json(buf, step.source)
    buf.write_char('}')
  }
  buf.write_string("]}")
}

///|
/// 将单路径决策报告序列化为确定性 JSON 字符串。
pub fn PathDecision::to_json_string(self : PathDecision) -> String {
  let buf = StringBuilder()
  write_decision_json(buf, self)
  buf.to_string()
}

///|
/// 将深度归因报告序列化为确定性 JSON 字符串。
pub fn ExplainDetail::to_json_string(self : ExplainDetail) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"decision\":")
  write_decision_json(buf, self.decision)
  buf.write_string(",\"blocked_negations\":[")
  for i = 0; i < self.blocked_negations.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let r = self.blocked_negations[i]
    buf.write_string("{\"rule_id\":")
    buf.write_string(r.id.to_string())
    buf.write_string(",\"normalized_pattern\":")
    write_json_string(buf, r.normalized_pattern)
    buf.write_string(",\"source\":")
    write_rule_source_json(buf, r.source)
    buf.write_char('}')
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
/// 依次返回保留、忽略和无效三个分组的 JSON 记录迭代器，各记录可独立解析。
pub fn FilterReport::json_records(
  self : FilterReport,
) -> (Iter[String], Iter[String], Iter[String]) {
  let included = self.included.iter().map(d => d.to_json_string())
  let ignored = self.ignored.iter().map(d => d.to_json_string())
  let invalid = self.invalid_paths
    .iter()
    .map(entry => {
      let buf = StringBuilder()
      let (raw, err) = entry
      buf.write_string("{\"raw\":")
      write_json_string(buf, raw)
      buf.write_string(",\"error\":")
      write_json_string(buf, err.message())
      buf.write_char('}')
      buf.to_string()
    })
  (included, ignored, invalid)
}

///|
/// Wrap the three comma-separated JSON sections in the filter report envelope.
/// Counts and sections both use included, ignored, invalid order.
pub fn filter_json_chunks(
  counts : (Int32, Int32, Int32),
  sections : (Iter[String], Iter[String], Iter[String]),
) -> Iter[String] {
  let (included_count, ignored_count, invalid_count) = counts
  let (included, ignored, invalid) = sections
  let header = StringBuilder()
  header.write_string("{\"included_count\":")
  header.write_string(included_count.to_string())
  header.write_string(",\"ignored_count\":")
  header.write_string(ignored_count.to_string())
  header.write_string(",\"invalid_count\":")
  header.write_string(invalid_count.to_string())
  header.write_string(",\"included\":[")
  let fragments = Iter::singleton(header.to_string())
    .concat(included)
    .concat(Iter::singleton("],\"ignored\":["))
    .concat(ignored)
    .concat(Iter::singleton("],\"invalid_paths\":["))
    .concat(invalid)
    .concat(Iter::singleton("]}"))
  Iter(() => {
    let buf = StringBuilder()
    let mut size = 0
    while size < 64 * 1024 {
      match fragments.next() {
        None => break
        Some(fragment) => {
          size = size + fragment.length()
          buf.write_string(fragment)
        }
      }
    }
    if size == 0 {
      None
    } else {
      Some(buf.to_string())
    }
  })
}

///|
/// 按需生成批量过滤报告的 JSON 片段，不含 CLI 追加的换行。
pub fn FilterReport::json_chunks(self : FilterReport) -> Iter[String] {
  let (included, ignored, invalid) = self.json_records()
  filter_json_chunks(
    (self.included.length(), self.ignored.length(), self.invalid_paths.length()),
    (
      included.intersperse(","),
      ignored.intersperse(","),
      invalid.intersperse(","),
    ),
  )
}

///|
/// 将批量过滤报告序列化为确定性 JSON 字符串。
pub fn FilterReport::to_json_string(self : FilterReport) -> String {
  let buf = StringBuilder()
  for chunk in self.json_chunks() {
    buf.write_string(chunk)
  }
  buf.to_string()
}

///|
/// 将静态审计报告序列化为确定性 JSON 字符串。
pub fn AuditReport::to_json_string(self : AuditReport) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"rule_count\":")
  buf.write_string(self.rule_count.to_string())
  buf.write_string(",\"error_count\":")
  buf.write_string(self.error_count.to_string())
  buf.write_string(",\"warning_count\":")
  buf.write_string(self.warning_count.to_string())
  buf.write_string(",\"info_count\":")
  buf.write_string(self.info_count.to_string())
  buf.write_string(",\"findings\":[")
  for i = 0; i < self.findings.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let f = self.findings[i]
    buf.write_string("{\"severity\":")
    write_json_string(buf, severity_label(f.severity))
    buf.write_string(",\"kind\":")
    write_json_string(buf, audit_kind_label(f.kind))
    buf.write_string(",\"source\":")
    write_rule_source_json(buf, f.source)
    buf.write_string(",\"related_source\":")
    match f.related_source {
      None => buf.write_string("null")
      Some(rel) => write_rule_source_json(buf, rel)
    }
    buf.write_string(",\"message\":")
    write_json_string(buf, f.message)
    buf.write_string(",\"suggestion\":")
    write_json_string(buf, f.suggestion)
    buf.write_char('}')
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
/// 将规则变更影响报告序列化为确定性 JSON 字符串。
pub fn ImpactReport::to_json_string(self : ImpactReport) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"total_entries\":")
  buf.write_string(self.total_entries.to_string())
  buf.write_string(",\"unchanged_included\":")
  buf.write_string(self.unchanged_included.to_string())
  buf.write_string(",\"unchanged_ignored\":")
  buf.write_string(self.unchanged_ignored.to_string())
  buf.write_string(",\"newly_ignored\":[")
  for i = 0; i < self.newly_ignored.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let item = self.newly_ignored[i]
    buf.write_string("{\"path\":")
    write_json_string(buf, item.path)
    buf.write_string(",\"is_dir\":")
    write_json_bool(buf, item.is_dir)
    buf.write_string(",\"before\":")
    write_decision_json(buf, item.before)
    buf.write_string(",\"after\":")
    write_decision_json(buf, item.after)
    buf.write_char('}')
  }
  buf.write_string("],\"newly_included\":[")
  for i = 0; i < self.newly_included.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let item = self.newly_included[i]
    buf.write_string("{\"path\":")
    write_json_string(buf, item.path)
    buf.write_string(",\"is_dir\":")
    write_json_bool(buf, item.is_dir)
    buf.write_string(",\"before\":")
    write_decision_json(buf, item.before)
    buf.write_string(",\"after\":")
    write_decision_json(buf, item.after)
    buf.write_char('}')
  }
  buf.write_string("],\"invalid_paths\":[")
  for i = 0; i < self.invalid_paths.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    let (raw, err) = self.invalid_paths[i]
    buf.write_string("{\"raw\":")
    write_json_string(buf, raw)
    buf.write_string(",\"error\":")
    write_json_string(buf, err.message())
    buf.write_char('}')
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
fn format_source_loc(src : RuleSource) -> String {
  src.file + ":" + src.line.to_string() + " (`" + src.raw_line + "`)"
}

///|
/// 将深度归因报告格式化为人类可读文本。
pub fn ExplainDetail::to_text(self : ExplainDetail) -> String {
  let d = self.decision
  let buf = StringBuilder()
  buf.write_string("Path: ")
  buf.write_string(d.path)
  if d.is_dir {
    buf.write_string(" (dir)")
  }
  buf.write_string("\nVerdict: ")
  buf.write_string(verdict_label(d.verdict))
  buf.write_string("\nReason: ")
  match d.reason {
    DefaultIncluded => buf.write_string("no matching rule (default included)")
    MatchedRule(_, src, act) => {
      buf.write_string("matched ")
      buf.write_string(action_label(act))
      buf.write_string(" rule at ")
      buf.write_string(format_source_loc(src))
    }
    BlockedByIgnoredParent(parent, _, src) => {
      buf.write_string("blocked by ignored ancestor directory '")
      buf.write_string(parent)
      buf.write_string("' via ")
      buf.write_string(format_source_loc(src))
    }
  }
  if !d.trace.is_empty() {
    buf.write_string("\nTrace:")
    for step in d.trace {
      buf.write_string("\n  - [")
      buf.write_string(action_label(step.action))
      if step.superseded {
        buf.write_string(", superseded")
      } else {
        buf.write_string(", effective")
      }
      buf.write_string("] ")
      buf.write_string(format_source_loc(step.source))
      buf.write_string(" on '")
      buf.write_string(step.matched_target)
      buf.write_char('\'')
    }
  }
  if !self.blocked_negations.is_empty() {
    buf.write_string("\nBlocked negations:")
    for r in self.blocked_negations {
      buf.write_string("\n  ! ")
      buf.write_string(format_source_loc(r.source))
    }
  }
  buf.to_string()
}

///|
/// 将静态审计报告格式化为人类可读文本。
pub fn AuditReport::to_text(self : AuditReport) -> String {
  let buf = StringBuilder()
  buf.write_string("Audited ")
  buf.write_string(self.rule_count.to_string())
  buf.write_string(" rules: ")
  buf.write_string(self.error_count.to_string())
  buf.write_string(" error(s), ")
  buf.write_string(self.warning_count.to_string())
  buf.write_string(" warning(s), ")
  buf.write_string(self.info_count.to_string())
  buf.write_string(" info")
  for f in self.findings {
    buf.write_string("\n[")
    buf.write_string(severity_label(f.severity))
    buf.write_string("][")
    buf.write_string(audit_kind_label(f.kind))
    buf.write_string("] ")
    buf.write_string(format_source_loc(f.source))
    buf.write_string(" -> ")
    buf.write_string(f.message)
    match f.related_source {
      None => ()
      Some(rel) => {
        buf.write_string("\n  related: ")
        buf.write_string(format_source_loc(rel))
      }
    }
    buf.write_string("\n  hint: ")
    buf.write_string(f.suggestion)
  }
  buf.to_string()
}

///|
/// 将规则变更影响报告格式化为人类可读文本。
pub fn ImpactReport::to_text(self : ImpactReport) -> String {
  let buf = StringBuilder()
  buf.write_string("Impact across ")
  buf.write_string(self.total_entries.to_string())
  buf.write_string(" entries: +")
  buf.write_string(self.newly_ignored.length().to_string())
  buf.write_string(" newly ignored, +")
  buf.write_string(self.newly_included.length().to_string())
  buf.write_string(" newly included, ")
  buf.write_string(self.unchanged_included.to_string())
  buf.write_string(" stayed included, ")
  buf.write_string(self.unchanged_ignored.to_string())
  buf.write_string(" stayed ignored")
  if !self.newly_ignored.is_empty() {
    buf.write_string("\nNewly ignored:")
    for item in self.newly_ignored {
      buf.write_string("\n  - ")
      buf.write_string(item.path)
      if item.is_dir {
        buf.write_char('/')
      }
    }
  }
  if !self.newly_included.is_empty() {
    buf.write_string("\nNewly included:")
    for item in self.newly_included {
      buf.write_string("\n  + ")
      buf.write_string(item.path)
      if item.is_dir {
        buf.write_char('/')
      }
    }
  }
  buf.to_string()
}
