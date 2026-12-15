///|
/// Ordered results of independent audits. Each entry retains its own sources.
pub struct AuditBatch {
  project_count : Int32
  rule_count : Int64
  error_count : Int64
  warning_count : Int64
  info_count : Int64
  priv projects : Array[(String, AuditReport)]
}

///|
/// Combine counts only. Never merge rule sets, even for repeated labels.
pub fn AuditBatch::new(reports : Array[(String, AuditReport)]) -> AuditBatch {
  let mut rules = 0L
  let mut errors = 0L
  let mut warnings = 0L
  let mut infos = 0L
  let projects = []
  for (name, report) in reports {
    projects.push((name, { ..report, findings: report.findings.copy(), }))
    rules += report.rule_count.to_int64()
    errors += report.error_count.to_int64()
    warnings += report.warning_count.to_int64()
    infos += report.info_count.to_int64()
  }
  {
    project_count: reports.length(),
    rule_count: rules,
    error_count: errors,
    warning_count: warnings,
    info_count: infos,
    projects,
  }
}

///|
/// Apply the same gate to all projects without discarding later results.
pub fn AuditBatch::failed(self : AuditBatch, strict~ : Bool = false) -> Bool {
  self.error_count > 0L || (strict && self.warning_count > 0L)
}

///|
fn project_label(name : String) -> String {
  let buf = StringBuilder()
  write_json_string(buf, name)
  buf.to_string()
}

///|
/// Wrap each existing single-project JSON stream without joining large strings.
pub fn AuditBatch::json_chunks(self : AuditBatch) -> Iter[String] {
  let header = "{\"project_count\":\{self.project_count},\"rule_count\":\{self.rule_count},\"error_count\":\{self.error_count},\"warning_count\":\{self.warning_count},\"info_count\":\{self.info_count},\"projects\":["
  let mut first = true
  let projects = self.projects
    .iter()
    .flat_map(pair => {
      let (name, report) = pair
      let comma = if first { "" } else { "," }
      first = false
      Iter::singleton(
        comma + "{\"target\":" + project_label(name) + ",\"report\":",
      )
      .concat(report.json_chunks())
      .concat(Iter::singleton("}"))
    })
  pack_report_chunks(
    Iter::singleton(header).concat(projects).concat(Iter::singleton("]}")),
  )
}

///|
/// Quote target names so tabs and newlines cannot split a project heading.
pub fn AuditBatch::text_chunks(self : AuditBatch) -> Iter[String] {
  let header = "Audited \{self.project_count} projects, \{self.rule_count} rules: \{self.error_count} error(s), \{self.warning_count} warning(s), \{self.info_count} info"
  let projects = self.projects
    .iter()
    .flat_map(entry => {
      let (name, report) = entry
      Iter::singleton("\nProject " + project_label(name) + "\n").concat(
        report.text_chunks(),
      )
    })
  pack_report_chunks(Iter::singleton(header).concat(projects))
}
