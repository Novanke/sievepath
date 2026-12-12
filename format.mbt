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
  let invalid = self.invalid_paths.iter().map(invalid_path_json)
  (included, ignored, invalid)
}

///|
fn invalid_path_json(entry : (String, PathError)) -> String {
  let buf = StringBuilder()
  let (raw, err) = entry
  buf.write_string("{\"raw\":")
  write_json_string(buf, raw)
  buf.write_string(",\"error\":")
  write_json_string(buf, err.message())
  buf.write_char('}')
  buf.to_string()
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
  pack_report_chunks(fragments)
}

///|
fn pack_report_chunks(fragments : Iter[String]) -> Iter[String] {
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
  collect_report_chunks(self.json_chunks())
}

///|
fn collect_report_chunks(chunks : Iter[String]) -> String {
  let buf = StringBuilder()
  for chunk in chunks {
    buf.write_string(chunk)
  }
  buf.to_string()
}

///|
fn audit_finding_json(f : AuditFinding) -> String {
  let buf = StringBuilder()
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
  buf.to_string()
}

///|
/// 按诊断顺序生成 JSON 片段。拼接结果与 to_json_string() 一致，不含 CLI 末尾换行。
pub fn AuditReport::json_chunks(self : AuditReport) -> Iter[String] {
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
  let records = self.findings.iter().map(audit_finding_json).intersperse(",")
  pack_report_chunks(
    Iter::singleton(buf.to_string())
    .concat(records)
    .concat(Iter::singleton("]}")),
  )
}

///|
/// 将静态审计报告序列化为确定性 JSON 字符串。
pub fn AuditReport::to_json_string(self : AuditReport) -> String {
  collect_report_chunks(self.json_chunks())
}

///|
fn path_impact_json(item : PathImpact) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"path\":")
  write_json_string(buf, item.path)
  buf.write_string(",\"is_dir\":")
  write_json_bool(buf, item.is_dir)
  buf.write_string(",\"before\":")
  write_decision_json(buf, item.before)
  buf.write_string(",\"after\":")
  write_decision_json(buf, item.after)
  buf.write_char('}')
  buf.to_string()
}

///|
/// 依次返回新增忽略、重新纳入和无效路径的 JSON 记录。
pub fn ImpactReport::json_records(
  self : ImpactReport,
) -> (Iter[String], Iter[String], Iter[String]) {
  (
    self.newly_ignored.iter().map(path_impact_json),
    self.newly_included.iter().map(path_impact_json),
    self.invalid_paths.iter().map(invalid_path_json),
  )
}

///|
/// 将按上述顺序排列的三组逗号分隔记录包装成完整报告。
pub fn impact_json_chunks(
  counts : ImpactCounts,
  sections : (Iter[String], Iter[String], Iter[String]),
) -> Iter[String] {
  let (ignored, included, invalid) = sections
  let header = "{\"total_entries\":\{counts.total_entries},\"unchanged_included\":\{counts.unchanged_included},\"unchanged_ignored\":\{counts.unchanged_ignored},\"newly_ignored\":["
  pack_report_chunks(
    Iter::singleton(header)
    .concat(ignored)
    .concat(Iter::singleton("],\"newly_included\":["))
    .concat(included)
    .concat(Iter::singleton("],\"invalid_paths\":["))
    .concat(invalid)
    .concat(Iter::singleton("]}")),
  )
}

///|
/// 将规则变更影响报告序列化为确定性 JSON 字符串。
pub fn ImpactReport::to_json_string(self : ImpactReport) -> String {
  let (ignored, included, invalid) = self.json_records()
  collect_report_chunks(
    impact_json_chunks(
      self.counts(),
      (
        ignored.intersperse(","),
        included.intersperse(","),
        invalid.intersperse(","),
      ),
    ),
  )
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
fn audit_finding_text(f : AuditFinding) -> String {
  let buf = StringBuilder()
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
  buf.to_string()
}

///|
/// 按诊断顺序生成人类可读的文本片段。拼接结果与 to_text() 一致，不含 CLI 末尾换行。
pub fn AuditReport::text_chunks(self : AuditReport) -> Iter[String] {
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
  pack_report_chunks(
    Iter::singleton(buf.to_string()).concat(
      self.findings.iter().map(audit_finding_text),
    ),
  )
}

///|
/// 将静态审计报告格式化为人类可读文本。
pub fn AuditReport::to_text(self : AuditReport) -> String {
  collect_report_chunks(self.text_chunks())
}

///|
/// 依次返回以换行开头的新增忽略和重新纳入文本记录。
pub fn ImpactReport::text_records(
  self : ImpactReport,
) -> (Iter[String], Iter[String]) {
  (
    self.newly_ignored
    .iter()
    .map(item => "\n  - " + item.path + (if item.is_dir { "/" } else { "" })),
    self.newly_included
    .iter()
    .map(item => "\n  + " + item.path + (if item.is_dir { "/" } else { "" })),
  )
}

///|
/// 将文本记录与计数和非空分组的标题组合。
pub fn impact_text_chunks(
  counts : ImpactCounts,
  sections : (Iter[String], Iter[String]),
) -> Iter[String] {
  let (ignored, included) = sections
  let header = "Impact across \{counts.total_entries} entries: +\{counts.newly_ignored} newly ignored, +\{counts.newly_included} newly included, \{counts.unchanged_included} stayed included, \{counts.unchanged_ignored} stayed ignored"
  let mut fragments = Iter::singleton(header)
  if counts.newly_ignored > 0 {
    fragments = fragments
      .concat(Iter::singleton("\nNewly ignored:"))
      .concat(ignored)
  }
  if counts.newly_included > 0 {
    fragments = fragments
      .concat(Iter::singleton("\nNewly included:"))
      .concat(included)
  }
  pack_report_chunks(fragments)
}

///|
/// 将规则变更影响报告格式化为人类可读文本。
pub fn ImpactReport::to_text(self : ImpactReport) -> String {
  collect_report_chunks(impact_text_chunks(self.counts(), self.text_records()))
}
