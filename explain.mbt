///|
/// 批量路径过滤汇总结果。
#derive(Eq, Debug)
pub struct FilterReport {
  included : Array[PathDecision]
  ignored : Array[PathDecision]
  invalid_paths : Array[(String, PathError)]
}

///|
/// 详细归因报告：除完整决策外，当路径因父目录剪枝被阻断时，
/// 额外列出所有本可匹配该路径但因父目录被忽略而失效的否定规则。
#derive(Eq, Debug)
pub struct ExplainDetail {
  decision : PathDecision
  blocked_negations : Array[CompiledRule]
}

///|
/// 规则文件作用域或单路径解释目标不合法。
#derive(Eq, Debug)
pub(all) enum ExplainInputError {
  InvalidScope(PathError)
  InvalidTarget(PathError)
}

///|
pub fn ExplainInputError::message(self : ExplainInputError) -> String {
  match self {
    InvalidScope(error) => error.message()
    InvalidTarget(error) => "invalid path: " + error.message()
  }
}

///|
/// 从多份规则文件直接解释一个路径，保留完整规则集的规则编号。
/// 只编译目标作用域的规则。较早的其他作用域仅校验语法以分配编号。
pub fn explain_from_files(
  files : Array[RuleFileInput],
  path : String,
  is_dir~ : Bool = false,
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[ExplainDetail, ExplainInputError] {
  let ordered = match ordered_rule_files(files, options) {
    Ok(ordered) => ordered
    Err(error) => return Err(InvalidScope(error))
  }
  let target = match options.normalize_entry(path, is_dir~) {
    Ok(target) => target
    Err(error) => return Err(InvalidTarget(error))
  }
  let case_sensitive = options.case_sensitive
  let gitignore = options.prune_ignored_dirs
  // Later scopes cannot affect any returned rule ID, even if they contain valid rules.
  let mut limit = ordered.length()
  while limit > 0 {
    if target.has_child_scope(ordered[limit - 1].0, case_sensitive~) {
      break
    }
    limit -= 1
  }
  let rules : Array[CompiledRule] = []
  let mut next_id = 1
  for index in 0..<limit {
    let (scope, _, file) = ordered[index]
    if target.has_child_scope(scope, case_sensitive~) {
      next_id = compile_ordered_rule_file(
        file,
        scope,
        next_id,
        rules,
        None,
        gitignore~,
      )
    } else {
      for line in rule_lines(file.content) {
        if rule_line_has_id(line, gitignore~) {
          next_id += 1
        }
      }
    }
  }
  let ruleset : RuleSet = { rules, parse_issues: [], options, }
  Ok(ruleset.explain_normalized_detailed(target))
}

///|
/// 返回最终决定该路径裁定的规则来源；若默认保留则返回 `None`。
pub fn PathDecision::effective_rule(self : PathDecision) -> RuleSource? {
  match self.reason {
    DefaultIncluded => None
    MatchedRule(_, src, _) => Some(src)
    BlockedByIgnoredParent(_, _, src) => Some(src)
  }
}

///|
/// 解释单一路径为何被纳入或忽略，返回包含完整命中轨迹的 `PathDecision`。
pub fn RuleSet::explain(
  self : RuleSet,
  path : String,
  is_dir~ : Bool = false,
) -> Result[PathDecision, PathError] {
  match self.options.normalize_entry(path, is_dir~) {
    Err(e) => Err(e)
    Ok(norm) => Ok(self.evaluate_normalized(norm))
  }
}

///|
/// 深度解释单一路径的裁定原因，并识别因父目录剪枝而失效的否定规则。
pub fn RuleSet::explain_detailed(
  self : RuleSet,
  path : String,
  is_dir~ : Bool = false,
) -> Result[ExplainDetail, PathError] {
  self.options
  .normalize_entry(path, is_dir~)
  .map(norm => self.explain_normalized_detailed(norm))
}

///|
fn RuleSet::explain_normalized_detailed(
  self : RuleSet,
  norm : NormalizedPath,
) -> ExplainDetail {
  let decision = self.evaluate_normalized(norm)
  let blocked_negations : Array[CompiledRule] = []
  match decision.reason {
    BlockedByIgnoredParent(_, _, _) =>
      for rule in self.rules {
        if rule.action == Include &&
          rule.match_scoped(
            norm,
            case_sensitive=self.options.case_sensitive,
            gitignore=true,
          ) {
          blocked_negations.push(rule)
        }
      }
    _ => ()
  }
  { decision, blocked_negations, }
}

///|
/// 对一组带目录标记的路径条目执行批量过滤，分别归集保留项、忽略项与非法路径。
pub fn RuleSet::filter_entries(
  self : RuleSet,
  entries : Array[PathEntry],
) -> FilterReport {
  let included : Array[PathDecision] = []
  let ignored : Array[PathDecision] = []
  let invalid_paths : Array[(String, PathError)] = []
  let parents = if self.options.prune_ignored_dirs && entries.length() > 1 {
    Some(Map([]))
  } else {
    None
  }
  for entry in entries {
    match self.options.normalize_entry(entry.path, is_dir=entry.is_dir) {
      Err(err) => invalid_paths.push((entry.path, err))
      Ok(norm) => {
        let decision = self.evaluate_with_parents(norm, parents)
        match decision.verdict {
          Included => included.push(decision)
          Ignored => ignored.push(decision)
        }
      }
    }
  }
  { included, ignored, invalid_paths, }
}

///|
/// 对字符串路径数组执行批量过滤（按规则集的路径选项识别目录后缀）。
pub fn RuleSet::filter_paths(
  self : RuleSet,
  paths : Array[String],
) -> FilterReport {
  let entries : Array[PathEntry] = []
  for p in paths {
    entries.push(PathEntry::new(p))
  }
  self.filter_entries(entries)
}
