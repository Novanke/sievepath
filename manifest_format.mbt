///|
/// Quote untrusted names in both terminals and JSON.
fn manifest_quote(value : String) -> String {
  let buf = StringBuilder()
  write_json_string(buf, value)
  buf.to_string()
}

///|
pub fn ForbiddenFile::to_json_string(self : ForbiddenFile) -> String {
  "{\"path\":" +
  manifest_quote(self.path) +
  ",\"pattern\":" +
  manifest_quote(self.pattern) +
  "}"
}

///|
pub fn ForbiddenFile::to_text(self : ForbiddenFile) -> String {
  "[forbidden] " +
  manifest_quote(self.path) +
  " matched " +
  manifest_quote(self.pattern)
}

///|
/// Frame a staged stream of comma-separated ForbiddenFile JSON records.
pub fn ManifestSummary::json_chunks(
  self : ManifestSummary,
  records : Iter[String],
) -> Iter[String] {
  Iter::singleton(self.json_prefix())
  .concat(records)
  .concat(Iter::singleton("]}"))
}

///|
fn ManifestSummary::json_prefix(self : ManifestSummary) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"passed\":")
  write_json_bool(buf, self.passed())
  buf.write_string(
    ",\"included_files\":\{self.included_files},\"ignored_files\":\{self.ignored_files},\"missing\":[",
  )
  for i, glob in self.missing {
    if i > 0 {
      buf.write_char(',')
    }
    write_json_string(buf, glob)
  }
  buf.write_string(
    "],\"forbidden_count\":\{self.forbidden_count},\"forbidden\":[",
  )
  buf.to_string()
}

///|
pub fn ManifestSummary::to_text(self : ManifestSummary) -> String {
  let buf = StringBuilder()
  buf.write_string(if self.passed() { "PASS" } else { "FAIL" })
  buf.write_string(
    " included=\{self.included_files} ignored=\{self.ignored_files} missing=\{self.missing.length()} forbidden=\{self.forbidden_count}",
  )
  for glob in self.missing {
    buf.write_string("\n[missing] ")
    write_json_string(buf, glob)
  }
  buf.to_string()
}

///|
pub fn ManifestReport::to_json_string(self : ManifestReport) -> String {
  let buf = StringBuilder()
  buf.write_string(self.summary.json_prefix())
  for i, hit in self.forbidden {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string(hit.to_json_string())
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
pub fn ManifestReport::to_text(self : ManifestReport) -> String {
  let buf = StringBuilder()
  buf.write_string(self.summary.to_text())
  for hit in self.forbidden {
    buf.write_char('\n')
    buf.write_string(hit.to_text())
  }
  buf.to_string()
}
