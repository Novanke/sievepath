///|
fn MissingReason::label(self : MissingReason) -> String {
  match self {
    NotFound => "not_found"
    IsDirectory => "is_directory"
    NoIncludedMatch => "no_included_match"
    Ignored(BlockedByIgnoredParent(_, _, _)) => "blocked_by_ignored_parent"
    Ignored(_) => "ignored"
  }
}

///|
fn MissingDetail::write_json(self : MissingDetail, buf : StringBuilder) -> Unit {
  buf.write_string("{\"pattern\":")
  write_json_string(buf, self.pattern)
  if self.path is Some(path) {
    buf.write_string(",\"path\":")
    write_json_string(buf, path)
  }
  buf.write_string(",\"reason\":")
  write_json_string(buf, self.reason.label())
  if self.reason is Ignored(decision) {
    buf.write_string(",\"evidence\":")
    write_reason_json(buf, decision)
  }
  buf.write_char('}')
}

///|
fn MissingDetail::write_text(self : MissingDetail, buf : StringBuilder) -> Unit {
  buf.write_string("\n[reason] ")
  write_json_string(buf, self.pattern)
  buf.write_string(" " + self.reason.label())
  if self.path is Some(path) {
    buf.write_string(" path=")
    write_json_string(buf, path)
  }
  guard self.reason is Ignored(decision) else { return }
  let source = match decision {
    BlockedByIgnoredParent(parent, _, source) => {
      buf.write_string(" parent=")
      write_json_string(buf, parent)
      source
    }
    MatchedRule(_, source, _) => source
    DefaultIncluded => return
  }
  buf.write_string(" via ")
  write_json_string(buf, source.file)
  buf.write_string(":\{source.line} ")
  write_json_string(buf, source.raw_line)
}

///|
/// Frame a staged stream of comma-separated forbidden records.
pub fn ManifestCheck::json_chunks(
  self : ManifestCheck,
  records : Iter[String],
) -> Iter[String] {
  Iter::singleton(self.summary.json_prefix(details=self.missing_details))
  .concat(records)
  .concat(Iter::singleton("]}"))
}

///|
/// Summary and explanations only. Append staged forbidden lines separately.
pub fn ManifestCheck::to_text(self : ManifestCheck) -> String {
  guard self.missing_details is Some(items) else {
    return self.summary.to_text()
  }
  let buf = StringBuilder()
  buf.write_string(self.summary.to_text())
  for item in items {
    item.write_text(buf)
  }
  buf.to_string()
}

///|
pub fn ExplainedManifestReport::to_json_string(
  self : ExplainedManifestReport,
) -> String {
  self.report.format_json(Some(self.missing_details))
}

///|
pub fn ExplainedManifestReport::to_text(
  self : ExplainedManifestReport,
) -> String {
  self.report.format_text(Some(self.missing_details))
}
