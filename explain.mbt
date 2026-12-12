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
/// 逐文件解释失败。读取错误携带原始输入中的零起始索引。
#derive(Eq, Debug)
pub(all) enum ExplainReadError[E] {
  RuleReadFailed(Int32, E)
  InputFailed(ExplainInputError)
}

///|
priv struct ExplainPlan {
  target : NormalizedPath
  ordered : Array[(Array[String], Int32)]
  limit : Int32
}

///|
fn prepare_explain(
  file_count : Int32,
  scope_at : (Int32) -> String,
  path : String,
  is_dir : Bool,
  options : EvalOptions,
) -> Result[ExplainPlan, ExplainInputError] {
  let ordered = match ordered_rule_scopes(file_count, scope_at, options) {
    Ok(ordered) => ordered
    Err(error) => return Err(InvalidScope(error))
  }
  let target = match options.normalize_entry(path, is_dir~) {
    Ok(target) => target
    Err(error) => return Err(InvalidTarget(error))
  }
  let mut limit = ordered.length()
  while limit > 0 {
    if target.has_child_scope(
        ordered[limit - 1].0,
        case_sensitive=options.case_sensitive,
      ) {
      break
    }
    limit -= 1
  }
  Ok({ target, ordered, limit, })
}

///|
fn count_valid_rule_lines(content : String, gitignore~ : Bool) -> Int32 {
  let mut count = 0
  for line in rule_lines(content) {
    if rule_line_has_id(line, gitignore~) {
      count += 1
    }
  }
  count
}

///|
/// 从多份规则文件直接解释一个路径，保留完整规则集的规则编号。
/// 保留命中目标或相关祖先的规则，按有效规则总数分配编号。
pub fn explain_from_files(
  files : Array[RuleFileInput],
  path : String,
  is_dir~ : Bool = false,
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[ExplainDetail, ExplainInputError] {
  let plan = match
    prepare_explain(
      files.length(),
      i => files[i].scope_dir,
      path,
      is_dir,
      options,
    ) {
    Ok(plan) => plan
    Err(error) => return Err(error)
  }
  let case_sensitive = options.case_sensitive
  let gitignore = options.prune_ignored_dirs
  let matches : ExplainMatches = { rules: [], valid_count: 0, }
  for rank in 0..<plan.limit {
    let (scope, index) = plan.ordered[rank]
    let file = files[index]
    if plan.target.has_child_scope(scope, case_sensitive~) {
      let visit = matches.file_visitor(file.file, scope, plan.target, options)
      for line_number, line in rule_lines(file.content).iter2() {
        visit(line_number + 1, line)
      }
    } else {
      matches.valid_count += count_valid_rule_lines(file.content, gitignore~)
    }
  }
  let ruleset : RuleSet = { rules: matches.rules, parse_issues: [], options, }
  Ok(ruleset.explain_normalized_detailed(plan.target))
}

///|
priv enum RuleFileContribution {
  Counted(Int32)
  Matched(ExplainMatches)
}

///|
/// 按输入顺序逐个调用 read，在首次读取失败时停止。
/// 读取优先于作用域和目标错误，匹配规则编号仍按作用域深度和输入顺序生成。
pub fn[E] explain_from_reader(
  files : Array[RuleFileLocation],
  path : String,
  read~ : (Int32) -> Result[String, E],
  is_dir~ : Bool = false,
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[ExplainDetail, ExplainReadError[E]] {
  explain_from_chunks(
    files,
    path,
    read=(index, emit) => {
      read(index).map(content => if emit is Some(write) { write(content) })
    },
    is_dir~,
    options~,
  )
}

///|
/// 按输入顺序读取规则文件，接收已解码文本块并在成功读完后完成解释。
/// 传给 read 的回调为 None 时，调用方只需读完文件以报告读取错误。
pub fn[E] explain_from_chunks(
  files : Array[RuleFileLocation],
  path : String,
  read~ : (Int32, ((String) -> Unit)?) -> Result[Unit, E],
  is_dir~ : Bool = false,
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[ExplainDetail, ExplainReadError[E]] {
  let plan = match
    prepare_explain(
      files.length(),
      i => files[i].scope_dir,
      path,
      is_dir,
      options,
    ) {
    Ok(plan) => plan
    Err(error) => {
      // Match read-all callers: a failed read takes precedence over input errors.
      for index in 0..<files.length() {
        if read(index, None) is Err(cause) {
          return Err(RuleReadFailed(index, cause))
        }
      }
      return Err(InputFailed(error))
    }
  }
  let ranks = FixedArray::make(files.length(), -1)
  for rank in 0..<plan.limit {
    ranks[plan.ordered[rank].1] = rank
  }
  let contributions = FixedArray::make(plan.limit, Counted(0))
  let gitignore = options.prune_ignored_dirs
  for index in 0..<files.length() {
    let rank = ranks[index]
    if rank < 0 {
      if read(index, None) is Err(error) {
        return Err(RuleReadFailed(index, error))
      }
      continue
    }
    let (scope, _) = plan.ordered[rank]
    let relevant = plan.target.has_child_scope(
      scope,
      case_sensitive=options.case_sensitive,
    )
    let matches : ExplainMatches = { rules: [], valid_count: 0, }
    let visit_line = if relevant {
      matches.file_visitor(files[index].file, scope, plan.target, options)
    } else {
      (_, line) => {
        if rule_line_has_id(line, gitignore~) {
          matches.valid_count += 1
        }
      }
    }
    let outcome = visit_streamed_rule_lines(
      emit => read(index, Some(emit)),
      visit_line,
    )
    if outcome is Err(error) {
      return Err(RuleReadFailed(index, error))
    }
    contributions[rank] = if relevant {
      Matched(matches)
    } else {
      Counted(matches.valid_count)
    }
  }
  let rules : Array[CompiledRule] = []
  let mut offset = 0
  for rank in 0..<plan.limit {
    match contributions[rank] {
      Counted(count) => offset += count
      Matched(matches) => {
        if offset == 0 {
          rules.append(matches.rules)
        } else {
          for rule in matches.rules {
            rules.push({ ..rule, id: offset + rule.id, })
          }
        }
        offset += matches.valid_count
        contributions[rank] = Counted(0)
      }
    }
  }
  let ruleset : RuleSet = { rules, parse_issues: [], options, }
  Ok(ruleset.explain_normalized_detailed(plan.target))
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
