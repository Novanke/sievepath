///|
priv struct ExplainMatches {
  rules : Array[CompiledRule]
  mut valid_count : Int32
}

///|
fn ExplainMatches::file_visitor(
  self : ExplainMatches,
  file : String,
  scope : Array[String],
  target : NormalizedPath,
  options : EvalOptions,
) -> (Int32, StringView) -> Unit {
  // The scope has already been checked against the target. Every proper prefix
  // of this relative path represents an ancestor strictly below that scope.
  let relative = target.segments.exact_view(start=scope.length())
  let ancestors = Array::makei(relative.length() - 1, index => {
    relative[:index + 1]
  })
  let case_sensitive = options.case_sensitive
  let gitignore = options.prune_ignored_dirs
  file_rule_visitor(
    file,
    scope,
    self.valid_count + 1,
    rule => {
      self.valid_count += 1
      if rule.match_relative(
          relative,
          is_dir=target.is_dir,
          case_sensitive~,
          gitignore~,
        ) {
        // A matching Include is also needed if an ancestor blocks this target.
        self.rules.push(rule)
      } else if gitignore || rule.action == Ignore {
        for ancestor in ancestors {
          if rule.match_relative(
              ancestor,
              is_dir=true,
              case_sensitive~,
              gitignore~,
            ) {
            self.rules.push(rule)
            break
          }
        }
      }
    },
    None,
    gitignore~,
  )
}
