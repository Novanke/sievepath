///|
/// Compile one root rule file from synchronous, decoded chunks. Return the
/// reader's error without publishing any partially compiled rules.
pub fn[E] RuleSet::from_chunks(
  read : ((String) -> Unit) -> Result[Unit, E],
  file~ : String = ".gitignore",
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[RuleSet, E] {
  let rules = []
  let parse_issues = []
  let visit = file_rule_visitor(
    file,
    [],
    1,
    rule => rules.push(rule),
    Some(parse_issues),
    gitignore=options.prune_ignored_dirs,
    detach=true,
  )
  visit_streamed_rule_lines(read, visit).map(_ => {
    rules,
    parse_issues,
    options,
  })
}

///|
/// Assemble root-file programs under logical file names and scopes. Stable
/// depth ordering and global IDs follow from_files. Pattern arrays are shared
/// across views: treat the inputs and returned rules as read-only.
pub fn RuleSet::compose_shared(
  files : Array[(RuleFileLocation, RuleSet)],
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[RuleSet, String] {
  let ordered = match
    ordered_rule_scopes(files.length(), i => files[i].0.scope_dir, options) {
    Err(error) => return Err(error.message())
    Ok(order) => order
  }
  let rules : Array[CompiledRule] = []
  let parse_issues : Array[ParseIssue] = []
  for (scope_segments, i) in ordered {
    let (location, program) = files[i]
    if program.options != options {
      return Err("incompatible evaluation options for " + location.file)
    }
    let scope_dir = join_segments(scope_segments)
    fn relocate(source : RuleSource) -> RuleSource {
      if source.file == location.file && source.scope_dir == scope_dir {
        source
      } else {
        { ..source, file: location.file, scope_dir, }
      }
    }
    for rule in program.rules {
      if !rule.scope_segments.is_empty() || rule.source.scope_dir != "" {
        return Err("expected root rules for " + location.file)
      }
      let id = rules.length() + 1
      if rule.id == id && scope_dir == "" && rule.source.file == location.file {
        rules.push(rule)
      } else {
        rules.push({
          ..rule,
          id,
          source: relocate(rule.source),
          scope_segments,
        })
      }
    }
    for issue in program.parse_issues {
      if issue.source.scope_dir != "" {
        return Err("expected root rules for " + location.file)
      }
      parse_issues.push({ ..issue, source: relocate(issue.source), })
    }
  }
  Ok({ rules, parse_issues, options, })
}
