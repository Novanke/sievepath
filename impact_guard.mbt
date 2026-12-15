///|
/// Compile once and check multiple batches. Globs apply to changed paths only.
pub struct ImpactGuard {
  priv ignored : Array[CompiledRule]
  priv included : Array[CompiledRule]
  priv case_sensitive : Bool
}

///|
/// The first matching protection pattern, alongside the original diff evidence.
#derive(Eq, Debug)
pub struct ImpactRisk {
  change : PathImpact
  pattern : String
}

///|
fn compile_protections(
  patterns : Array[String],
) -> Result[Array[CompiledRule], String] {
  let out = []
  for pattern in patterns {
    if pattern.contains("\u{0000}") ||
      pattern.contains("\n") ||
      pattern.contains("\r") {
      return Err("expected one protection glob without NUL or line breaks")
    }
    // Treat ./ as a root anchor, not a literal directory named ".".
    // Keep the original option spelling in risk evidence.
    let glob = match pattern.strip_prefix("./") {
      Some(rest) => "/" + rest.to_owned()
      None => pattern
    }
    match compile_rule(glob) {
      Err(error) => return Err(pattern + ": " + error.message())
      Ok(rule) => {
        if rule.action == Include {
          return Err("protection globs do not accept negation: " + pattern)
        }
        for segment in rule.segments {
          match literal_segment_text(segment) {
            Some(".") | Some("..") =>
              return Err("invalid protection path segment: " + pattern)
            _ => ()
          }
        }
        out.push({ ..rule, source: { ..rule.source, raw_line: pattern, }, })
      }
    }
  }
  Ok(out)
}

///|
/// Use positive generic globs relative to the comparison root. No implicit defaults.
pub fn ImpactGuard::new(
  deny_ignore~ : Array[String] = [],
  deny_include~ : Array[String] = [],
  case_sensitive~ : Bool = true,
) -> Result[ImpactGuard, String] {
  if deny_ignore.is_empty() && deny_include.is_empty() {
    return Err("expected at least one protection glob")
  }
  compile_protections(deny_ignore).bind(ignored => {
    compile_protections(deny_include).map(included => {
      ignored,
      included,
      case_sensitive,
    })
  })
}

///|
/// Reject incomplete comparisons. Paths are already canonical; do not reinterpret
/// literal POSIX backslashes as separators. Check the destination spelling.
pub fn ImpactGuard::check(
  self : ImpactGuard,
  report : ImpactReport,
) -> Result[Array[ImpactRisk], String] {
  if !report.invalid_paths.is_empty() {
    let (path, error) = report.invalid_paths[0]
    return Err("invalid comparison path " + path + ": " + error.message())
  }
  let risks : Array[ImpactRisk] = []
  for
    (changes, patterns) in [
      (report.newly_ignored, self.ignored),
      (report.newly_included, self.included),
    ] {
    if patterns.is_empty() {
      continue
    }
    for change in changes {
      let segments = change.after.path
        .split("/")
        .map(s => s.to_owned())
        .collect()
      for rule in patterns {
        if rule.match_relative(
            segments.exact_view(),
            is_dir=change.after.is_dir,
            case_sensitive=self.case_sensitive,
            gitignore=false,
          ) {
          risks.push({ change, pattern: rule.source.raw_line, })
          break
        }
      }
    }
  }
  Ok(risks)
}

///|
fn ImpactRisk::direction(self : ImpactRisk) -> String {
  if self.change.after.verdict == Ignored {
    "newly_ignored"
  } else {
    "newly_included"
  }
}

///|
/// Compact risk record. The full decision trace remains in the impact report.
pub fn ImpactRisk::to_json_string(self : ImpactRisk) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"kind\":\"" + self.direction() + "\",\"path\":")
  write_json_string(buf, self.change.after.path)
  buf.write_string(",\"is_dir\":")
  write_json_bool(buf, self.change.after.is_dir)
  buf.write_string(",\"pattern\":")
  write_json_string(buf, self.pattern)
  buf.write_char('}')
  buf.to_string()
}

///|
pub fn ImpactRisk::to_text(self : ImpactRisk) -> String {
  let buf = StringBuilder()
  buf.write_string("[risk] " + self.direction() + " ")
  write_json_string(buf, self.change.after.path)
  buf.write_string(" matched ")
  write_json_string(buf, self.pattern)
  buf.to_string()
}
