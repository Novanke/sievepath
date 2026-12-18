///|
/// Reusable positive globs for the final set of included files.
pub struct ManifestPolicy {
  priv required : Array[CompiledRule]
  priv forbidden : Array[CompiledRule]
}

///|
/// Each included file is reported once, with its first forbidden pattern.
#derive(Eq, Debug)
pub struct ForbiddenFile {
  path : String
  pattern : String
}

///|
/// Missing globs follow policy order. Counts exclude directories.
#derive(Eq, Debug)
pub struct ManifestSummary {
  included_files : Int32
  ignored_files : Int32
  missing : Array[String]
  forbidden_count : Int32
}

///|
#derive(Eq, Debug)
pub struct ManifestReport {
  summary : ManifestSummary
  forbidden : Array[ForbiddenFile]
}

///|
pub fn ManifestSummary::passed(self : ManifestSummary) -> Bool {
  self.missing.is_empty() && self.forbidden_count == 0
}

///|
fn manifest_patterns(
  field : String,
  values : Array[String],
) -> Result[Array[CompiledRule], String] {
  match compile_protections(values) {
    Err(message) => Err(field + ": " + message)
    Ok(patterns) => {
      for pattern in patterns {
        if pattern.dir_only {
          return Err(
            field +
            ": expected a file glob, use dir/** for contents: " +
            pattern.source.raw_line,
          )
        }
      }
      Ok(patterns)
    }
  }
}

///|
/// Every required glob must match at least one included file. Use /LICENSE
/// for a root-only match and LICENSE for any basename. A ban always wins.
pub fn ManifestPolicy::new(
  required~ : Array[String] = [],
  forbidden~ : Array[String] = [],
) -> Result[ManifestPolicy, String] {
  if required.is_empty() && forbidden.is_empty() {
    return Err("expected at least one required or forbidden file glob")
  }
  manifest_patterns("required", required).bind(needed => {
    manifest_patterns("forbidden", forbidden).map(banned => {
      required: needed,
      forbidden: banned,
    })
  })
}

///|
/// Strict JSON input: unknown and duplicate fields must not silently disable a check.
pub fn ManifestPolicy::from_json_string(
  text : String,
) -> Result[ManifestPolicy, String] {
  let input = text.strip_prefix("\u{feff}").unwrap_or(text[:])
  let value = @json.parse(input, reject_duplicate_keys=true) catch {
    e => return Err("invalid policy JSON: " + e.to_string())
  }
  guard value is Object(fields) else { return Err("expected a policy object") }
  let required : Array[String] = []
  let forbidden : Array[String] = []
  for key, field in fields {
    let target = match key {
      "required" => required
      "forbidden" => forbidden
      _ => return Err("unknown policy field: " + key)
    }
    guard field is Array(values) else {
      return Err(key + ": expected an array of file globs")
    }
    for item in values {
      guard item is String(pattern) else {
        return Err(key + ": expected a string glob")
      }
      target.push(pattern)
    }
  }
  ManifestPolicy::new(required~, forbidden~)
}

///|
/// Check a complete snapshot, using the rule set's path and case options.
pub fn ManifestPolicy::verify(
  self : ManifestPolicy,
  rules : RuleSet,
  entries : Array[PathEntry],
) -> Result[ManifestReport, String] {
  let forbidden = []
  self
  .verify_batches(rules, Iter::singleton(entries), hit => forbidden.push(hit))
  .map(summary => { summary, forbidden, })
}

///|
/// Check one snapshot in batches. Exhaustion means the entire input was scanned.
/// Stage callback records until Ok: a later invalid path invalidates the entire result.
pub fn ManifestPolicy::verify_batches(
  self : ManifestPolicy,
  rules : RuleSet,
  batches : Iter[Array[PathEntry]],
  on_forbidden : (ForbiddenFile) -> Unit,
) -> Result[ManifestSummary, String] {
  if !rules.parse_issues.is_empty() {
    let issue = rules.parse_issues[0]
    return Err(
      "\{issue.source.file}:\{issue.source.line}: " + issue.error.message(),
    )
  }
  let satisfied = Array::make(self.required.length(), false)
  let mut pending = self.required.length()
  let mut included_files = 0
  let mut ignored_files = 0
  let mut forbidden_count = 0
  let case_sensitive = rules.options.case_sensitive
  for entries in batches {
    let report = rules.filter_entries(entries)
    if !report.invalid_paths.is_empty() {
      let (path, error) = report.invalid_paths[0]
      return Err("invalid manifest path " + path + ": " + error.message())
    }
    for decision in report.ignored {
      if !decision.is_dir {
        ignored_files += 1
      }
    }
    for decision in report.included {
      if decision.is_dir {
        continue
      }
      included_files += 1
      if pending == 0 && self.forbidden.is_empty() {
        continue
      }
      // Decisions already contain normalized paths, including literal POSIX backslashes.
      let segments = decision.path.split("/").map(s => s.to_owned()).collect()
      let parts = segments.exact_view()
      if pending > 0 {
        for index, pattern in self.required {
          if !satisfied[index] &&
            pattern.match_relative(
              parts,
              is_dir=false,
              case_sensitive~,
              gitignore=false,
            ) {
            satisfied[index] = true
            pending -= 1
          }
        }
      }
      for pattern in self.forbidden {
        if pattern.match_relative(
            parts,
            is_dir=false,
            case_sensitive~,
            gitignore=false,
          ) {
          forbidden_count += 1
          on_forbidden({
            path: decision.path,
            pattern: pattern.source.raw_line,
          })
          break
        }
      }
    }
  }
  let missing = []
  for index, pattern in self.required {
    if !satisfied[index] {
      missing.push(pattern.source.raw_line)
    }
  }
  Ok({ included_files, ignored_files, missing, forbidden_count, })
}
