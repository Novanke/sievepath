///|
/// Offsets refer only to the current generation, never to an earlier cache.
priv struct CachedFile {
  content : String
  rule_start : Int32
  rule_end : Int32
  issue_start : Int32
  issue_end : Int32
}

///|
priv struct RuleGeneration {
  current : RuleSet
  files : Map[(String, String, Int32), CachedFile]
}

///|
/// In-memory incremental compiler for one project and one set of options.
pub struct RuleCache {
  priv mut generation : RuleGeneration
}

///|
/// Files are identified by label, normalized scope and occurrence in that scope.
#derive(Eq, Debug)
pub struct RuleRefresh {
  compiled_files : Int32
  reused_files : Int32
  removed_files : Int32
  rule_count : Int32
  issue_count : Int32
}

///|
/// Start with an empty rule set. Create a separate cache for different options.
pub fn RuleCache::new(
  options~ : EvalOptions = EvalOptions::default(),
) -> RuleCache {
  {
    generation: {
      current: { rules: [], parse_issues: [], options, },
      files: Map([]),
    },
  }
}

///|
/// Supply the complete ordered input list. Omitted files are dropped.
/// Invalid scopes leave the previous generation intact. Syntax issues follow
/// RuleSet::from_files and are available through audit() and snapshot().
pub fn RuleCache::refresh(
  self : RuleCache,
  files : Array[RuleFileInput],
) -> Result[RuleRefresh, PathError] {
  let old = self.generation
  let options = old.current.options
  let ordered = match
    ordered_rule_scopes(files.length(), i => files[i].scope_dir, options) {
    Err(e) => return Err(e)
    Ok(order) => order
  }
  let seen : Map[(String, String), Int32] = Map([])
  let next : Map[(String, String, Int32), CachedFile] = Map([])
  let rules : Array[CompiledRule] = []
  let parse_issues : Array[ParseIssue] = []
  let mut reused = 0
  let mut removed = old.files.length()
  for (scope, index) in ordered {
    let input = files[index]
    let dir = join_segments(scope)
    let label = (input.file, dir)
    let occurrence = seen.get(label).unwrap_or(0)
    seen[label] = occurrence + 1
    let key = (input.file, dir, occurrence)
    let previous = old.files.get(key)
    if previous is Some(_) {
      removed -= 1
    }
    let rule_start = rules.length()
    let issue_start = parse_issues.length()
    if previous is Some(entry) && entry.content == input.content {
      reused += 1
      // IDs follow current scope order; a preceding edit can shift a whole file.
      for j in entry.rule_start..<entry.rule_end {
        let rule = old.current.rules[j]
        let id = rules.length() + 1
        rules.push(if rule.id == id { rule } else { { ..rule, id, } })
      }
      for j in entry.issue_start..<entry.issue_end {
        parse_issues.push(old.current.parse_issues[j])
      }
    } else {
      ignore(
        compile_ordered_rule_file(
          input,
          scope,
          rule_start + 1,
          rules,
          Some(parse_issues),
          gitignore=options.prune_ignored_dirs,
        ),
      )
    }
    next[key] = {
      content: input.content,
      rule_start,
      rule_end: rules.length(),
      issue_start,
      issue_end: parse_issues.length(),
    }
  }
  self.generation = { current: { rules, parse_issues, options, }, files: next, }
  Ok({
    compiled_files: files.length() - reused,
    reused_files: reused,
    removed_files: removed,
    rule_count: rules.length(),
    issue_count: parse_issues.length(),
  })
}

///|
fn copy_pattern_segments(
  segments : Array[PatternSegment],
) -> Array[PatternSegment] {
  segments.map(segment => {
    match segment {
      GlobStar => GlobStar
      Segment(atoms) =>
        Segment(
          atoms.map(atom => {
            match atom {
              CharClass(negative, items) => CharClass(negative, items.copy())
              _ => atom
            }
          }),
        )
    }
  })
}

///|
/// Public rule arrays are mutable, so never hand out a cache-owned pattern.
fn detached_rule(rule : CompiledRule) -> CompiledRule {
  {
    ..rule,
    scope_segments: rule.scope_segments.copy(),
    segments: copy_pattern_segments(rule.segments),
    git_byte_segments: rule.git_byte_segments.map(copy_pattern_segments),
  }
}

///|
/// Return an independent editable copy for diff or other RuleSet APIs.
pub fn RuleCache::snapshot(self : RuleCache) -> RuleSet {
  let current = self.generation.current
  {
    ..current,
    rules: current.rules.map(detached_rule),
    parse_issues: current.parse_issues.copy(),
  }
}

///|
/// Explain a path without copying the entire rule set.
pub fn RuleCache::explain_detailed(
  self : RuleCache,
  path : String,
  is_dir~ : Bool = false,
) -> Result[ExplainDetail, PathError] {
  self.generation.current
  .explain_detailed(path, is_dir~)
  .map(detail => {
    ..detail,
    blocked_negations: detail.blocked_negations.map(detached_rule),
  })
}

///|
/// Parent decisions are local to this batch and cannot survive a rule change.
pub fn RuleCache::filter_paths(
  self : RuleCache,
  paths : Array[String],
) -> FilterReport {
  self.generation.current.filter_paths(paths)
}

///|
/// Audit the current generation, including syntax issues in reused files.
pub fn RuleCache::audit(self : RuleCache) -> AuditReport {
  self.generation.current.audit()
}
