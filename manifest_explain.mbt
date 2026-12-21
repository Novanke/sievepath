///|
/// NotFound refers to the supplied snapshot. A glob or basename can
/// describe multiple paths, so it never receives a guessed cause.
#derive(Eq, Debug)
pub(all) enum MissingReason {
  NotFound
  IsDirectory
  Ignored(DecisionReason)
  NoIncludedMatch
}

///|
#derive(Eq, Debug)
pub struct MissingDetail {
  pattern : String
  path : String?
  reason : MissingReason
}

///|
/// Missing details, when requested, are in the same order as summary.missing.
#derive(Eq, Debug)
pub struct ManifestCheck {
  summary : ManifestSummary
  missing_details : Array[MissingDetail]?
}

///|
#derive(Eq, Debug)
pub struct ExplainedManifestReport {
  report : ManifestReport
  missing_details : Array[MissingDetail]
}

///|
/// Explain missing requirements from the same snapshot that determined pass/fail.
pub fn ManifestPolicy::verify_explained(
  self : ManifestPolicy,
  rules : RuleSet,
  entries : Array[PathEntry],
) -> Result[ExplainedManifestReport, String] {
  let forbidden = []
  self
  .check_batches(
    rules,
    Iter::singleton(entries),
    hit => forbidden.push(hit),
    explain=true,
  )
  .map(check => {
    report: { summary: check.summary, forbidden, },
    missing_details: check.missing_details.unwrap(),
  })
}

///|
/// Index only anchored literals. Never retain traces or unrelated entries.
priv struct MissingIndex {
  candidates : Map[String, MissingDetail]
  case_sensitive : Bool
}

///|
fn exact_manifest_path(pattern : CompiledRule) -> String? {
  if !pattern.anchored {
    return None
  }
  let parts = []
  for segment in pattern.segments {
    guard literal_segment_text(segment) is Some(name) else { return None }
    if name.contains("/") {
      return None
    }
    parts.push(name)
  }
  Some(parts.join("/"))
}

///|
fn MissingIndex::new(
  required : Array[CompiledRule],
  case_sensitive : Bool,
) -> MissingIndex {
  let candidates = Map([])
  for pattern in required {
    if exact_manifest_path(pattern) is Some(path) {
      let key = audit_match_key(path, case_sensitive)
      candidates[key] = {
        pattern: pattern.source.raw_line,
        path: Some(path),
        reason: NotFound,
      }
    }
  }
  { candidates, case_sensitive, }
}

///|
fn MissingIndex::observe(self : MissingIndex, entry : PathDecision) -> Unit {
  if self.candidates.is_empty() {
    return
  }
  let key = audit_match_key(entry.path, self.case_sensitive)
  guard self.candidates.get(key) is Some(previous) else { return }
  // With case folding, prefer a real ignored file over a directory,
  // and retain the first observation of the same kind across batches.
  if previous.reason is Ignored(_) ||
    (previous.reason == IsDirectory && entry.is_dir) {
    return
  }
  let reason : MissingReason = if entry.is_dir {
    IsDirectory
  } else {
    Ignored(entry.reason)
  }
  self.candidates[key] = { ..previous, path: Some(entry.path), reason, }
}

///|
fn MissingIndex::explain(
  self : MissingIndex,
  rule : CompiledRule,
) -> MissingDetail {
  let pattern = rule.source.raw_line
  guard exact_manifest_path(rule) is Some(path) else {
    return { pattern, path: None, reason: NoIncludedMatch, }
  }
  let found = self.candidates[audit_match_key(path, self.case_sensitive)]
  if found.reason == NotFound {
    { pattern, path: Some(path), reason: NotFound, }
  } else {
    { ..found, pattern, }
  }
}
