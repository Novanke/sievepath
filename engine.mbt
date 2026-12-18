///|
/// 解析规则文件时发现的单行语法问题。
#derive(Eq, Debug)
pub struct ParseIssue {
  source : RuleSource
  error : PatternError
}

///|
/// 规则编译与求值引擎容器。
#derive(Eq, Debug)
pub struct RuleSet {
  rules : Array[CompiledRule]
  parse_issues : Array[ParseIssue]
  options : EvalOptions
}

///|
/// 决策追踪中的单步命中记录。
#derive(Eq, Debug)
pub struct TraceStep {
  rule_id : Int32
  source : RuleSource
  action : RuleAction
  matched_target : String
  superseded : Bool
}

///|
/// 路径裁定原因说明。
#derive(Eq, Debug)
pub(all) enum DecisionReason {
  DefaultIncluded
  MatchedRule(Int32, RuleSource, RuleAction)
  BlockedByIgnoredParent(String, Int32, RuleSource)
}

///|
/// 针对单一路径的完整决策与归因报告。
#derive(Eq, Debug)
pub struct PathDecision {
  path : String
  is_dir : Bool
  verdict : Verdict
  reason : DecisionReason
  trace : Array[TraceStep]
}

///|
/// 跳过文件开头的 UTF-8 BOM，再按 `\n` 切分规则文本行。
fn rule_lines(content : String) -> Iter[StringView] {
  // BOM 属于文件编码。后续出现的 U+FEFF 仍是规则内容。
  let text = content.strip_prefix("\u{FEFF}").unwrap_or(content.exact_view())
  text.split("\n")
}

///|
fn ordered_rule_scopes(
  file_count : Int32,
  scope_at : (Int32) -> String,
  options : EvalOptions,
) -> Result[Array[(Array[String], Int32)], PathError] {
  let normalized_files : Array[(Array[String], Int32)] = []
  for index in 0..<file_count {
    match options.normalize_scope(scope_at(index)) {
      Err(e) => return Err(e)
      Ok(scope_segs) => normalized_files.push((scope_segs, index))
    }
  }
  // 按作用域深度排序，原始输入序号决定同深度文件的顺序。
  normalized_files.sort_by((a, b) => {
    let by_depth = a.0.length().compare(b.0.length())
    if by_depth == 0 {
      a.1.compare(b.1)
    } else {
      by_depth
    }
  })
  Ok(normalized_files)
}

///|
fn compile_ordered_rule_file(
  file_input : RuleFileInput,
  scope_segs : Array[String],
  first_id : Int32,
  rules : Array[CompiledRule],
  parse_issues : Array[ParseIssue]?,
  gitignore~ : Bool,
) -> Int32 {
  let start = rules.length()
  let compile_line = file_rule_visitor(
    file_input.file,
    scope_segs,
    first_id,
    rule => rules.push(rule),
    parse_issues,
    gitignore~,
  )
  for line_idx, line in rule_lines(file_input.content).iter2() {
    compile_line(line_idx + 1, line)
  }
  first_id + (rules.length() - start)
}

///|
fn file_rule_visitor(
  file : String,
  scope_segs : Array[String],
  first_id : Int32,
  on_rule : (CompiledRule) -> Unit,
  parse_issues : Array[ParseIssue]?,
  gitignore~ : Bool,
  detach~ : Bool = false,
) -> (Int32, StringView) -> Unit {
  let canonical_scope = join_segments(scope_segs)
  let mut next_id = first_id
  (line_number, line) => {
    if line.is_empty() || line.has_prefix("#") {
      return
    }
    // A short JS slice can pin the entire decoded input block.
    let raw_line = if detach &&
      line.data().length() >= 16384 &&
      line.length() <= 1024 {
      String::from_array(line.to_array())
    } else {
      line.to_owned()
    }
    let src = RuleSource::new(file, canonical_scope, line_number, raw_line)
    match parse_rule_line(raw_line, next_id, src, scope_segs, gitignore~) {
      Blank | Comment => ()
      Rule(compiled) => {
        on_rule(compiled)
        next_id += 1
      }
      Invalid(err_src, err) =>
        if parse_issues is Some(issues) {
          issues.push({ source: err_src, error: err, })
        }
    }
  }
}

///|
/// 从多个不同目录作用域的规则文件编译级联规则集。
/// 规则文件会自动按作用域目录深度升序稳定排序（根目录规则在前，子目录规则在后并拥有更高优先级）。
pub fn RuleSet::from_files(
  files : Array[RuleFileInput],
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[RuleSet, PathError] {
  let ordered = match
    ordered_rule_scopes(files.length(), i => files[i].scope_dir, options) {
    Ok(ordered) => ordered
    Err(error) => return Err(error)
  }
  let rules : Array[CompiledRule] = []
  let parse_issues : Array[ParseIssue] = []
  let mut next_id = 1
  for (scope, index) in ordered {
    next_id = compile_ordered_rule_file(
      files[index],
      scope,
      next_id,
      rules,
      Some(parse_issues),
      gitignore=options.prune_ignored_dirs,
    )
  }
  Ok({ rules, parse_issues, options, })
}

///|
/// 从单个规则文件内容构建规则集（默认作用于仓库根目录）。
pub fn RuleSet::from_gitignore(
  content : String,
  file~ : String = ".gitignore",
  scope_dir~ : String = "",
  options~ : EvalOptions = EvalOptions::default(),
) -> Result[RuleSet, PathError] {
  RuleSet::from_files([RuleFileInput::new(file, scope_dir, content)], options~)
}

///|
/// 对单一规范化目标执行规则顺序求值，返回裁定、原因及全部命中轨迹。
fn RuleSet::eval_single_target(
  self : RuleSet,
  target : NormalizedPath,
) -> (Verdict, DecisionReason, Array[TraceStep]) {
  let hits : Array[TraceStep] = []
  let mut verdict = Included
  let mut reason = DefaultIncluded
  for rule in self.rules {
    if rule.match_scoped(
        target,
        case_sensitive=self.options.case_sensitive,
        gitignore=true,
      ) {
      hits.push({
        rule_id: rule.id,
        source: rule.source,
        action: rule.action,
        matched_target: target.canonical,
        superseded: false,
      })
      verdict = match rule.action {
        Ignore => Ignored
        Include => Included
      }
      reason = MatchedRule(rule.id, rule.source, rule.action)
    }
  }
  if hits.length() > 1 {
    for i = 0; i < hits.length() - 1; i = i + 1 {
      let step = hits[i]
      hits[i] = {
        rule_id: step.rule_id,
        source: step.source,
        action: step.action,
        matched_target: step.matched_target,
        superseded: true,
      }
    }
  }
  (verdict, reason, hits)
}

///|
/// 在关闭父目录剪枝（类似 `.dockerignore` 扁平语义）时对目标及其祖先统一按规则顺序求值。
fn RuleSet::eval_flat_mode(
  self : RuleSet,
  target : NormalizedPath,
) -> PathDecision {
  let ancestors = target.ancestors()
  let hits : Array[TraceStep] = []
  let mut verdict = Included
  let mut reason = DefaultIncluded
  for rule in self.rules {
    let mut matched_on : String? = None
    if rule.matches(target, case_sensitive=self.options.case_sensitive) {
      matched_on = Some(target.canonical)
    } else if rule.action == Ignore {
      // 扁平模式下，忽略父目录的规则同样会使子路径进入忽略态，但后续显式 `!` 规则仍可重新放行
      for anc in ancestors {
        if rule.matches(anc, case_sensitive=self.options.case_sensitive) {
          matched_on = Some(anc.canonical)
          break
        }
      }
    }
    match matched_on {
      None => ()
      Some(m_target) => {
        hits.push({
          rule_id: rule.id,
          source: rule.source,
          action: rule.action,
          matched_target: m_target,
          superseded: false,
        })
        verdict = match rule.action {
          Ignore => Ignored
          Include => Included
        }
        reason = MatchedRule(rule.id, rule.source, rule.action)
      }
    }
  }
  if hits.length() > 1 {
    for i = 0; i < hits.length() - 1; i = i + 1 {
      let step = hits[i]
      hits[i] = {
        rule_id: step.rule_id,
        source: step.source,
        action: step.action,
        matched_target: step.matched_target,
        superseded: true,
      }
    }
  }
  {
    path: target.canonical,
    is_dir: target.is_dir,
    verdict,
    reason,
    trace: hits,
  }
}

///|
priv struct DirectoryBlock {
  reason : DecisionReason
  trace : Array[TraceStep]
}

///|
fn directory_block(
  path : String,
  verdict : Verdict,
  reason : DecisionReason,
  trace : Array[TraceStep],
) -> DirectoryBlock? {
  if verdict == Included {
    return None
  }
  let reason = match reason {
    MatchedRule(id, source, _) => BlockedByIgnoredParent(path, id, source)
    _ => reason
  }
  Some({ reason, trace, })
}

///|
fn RuleSet::find_directory_block(
  self : RuleSet,
  target : NormalizedPath,
  parents : Map[String, DirectoryBlock?]?,
) -> DirectoryBlock? {
  let mut parent_key = ""
  if parents is Some(cache) {
    // On a hit, no ancestor paths or rule matches need to be reconstructed.
    match target.canonical.rev_split_once("/") {
      None => return None
      Some((parent, _)) => parent_key = parent.to_owned()
    }
    if cache.get(parent_key) is Some(block) {
      return block
    }
  }
  for ancestor in target.ancestors() {
    if parents is Some(cache) && cache.get(ancestor.canonical) is Some(saved) {
      if saved is Some(_) {
        cache[parent_key] = saved
        return saved
      }
      continue
    }
    let (verdict, reason, trace) = self.eval_single_target(ancestor)
    let block = directory_block(ancestor.canonical, verdict, reason, trace)
    if parents is Some(cache) {
      cache[ancestor.canonical] = block
    }
    if block is Some(_) {
      if parents is Some(cache) {
        cache[parent_key] = block
      }
      return block
    }
  }
  None
}

///|
fn RuleSet::evaluate_with_parents(
  self : RuleSet,
  target : NormalizedPath,
  parents : Map[String, DirectoryBlock?]?,
) -> PathDecision {
  if !self.options.prune_ignored_dirs {
    return self.eval_flat_mode(target)
  }
  if self.find_directory_block(target, parents) is Some(block) {
    if target.is_dir && parents is Some(cache) {
      cache[target.canonical] = Some(block)
    }
    return {
      path: target.canonical,
      is_dir: target.is_dir,
      verdict: Ignored,
      reason: block.reason,
      // Keep sibling decisions independent for callers that edit traces.
      trace: if parents is Some(_) {
        block.trace.copy()
      } else {
        block.trace
      },
    }
  }
  let (verdict, reason, trace) = self.eval_single_target(target)
  if target.is_dir && parents is Some(cache) {
    cache[target.canonical] = directory_block(
      target.canonical,
      verdict,
      reason,
      trace,
    )
  }
  { path: target.canonical, is_dir: target.is_dir, verdict, reason, trace, }
}

///|
/// 对已规范化的路径执行完整求值并产出带归因链的 `PathDecision`。
pub fn RuleSet::evaluate_normalized(
  self : RuleSet,
  target : NormalizedPath,
) -> PathDecision {
  self.evaluate_with_parents(target, None)
}

///|
/// 判断给定路径是否被当前规则集忽略。
pub fn RuleSet::is_ignored(
  self : RuleSet,
  path : String,
  is_dir~ : Bool = false,
) -> Result[Bool, PathError] {
  match self.options.normalize_entry(path, is_dir~) {
    Err(e) => Err(e)
    Ok(norm) => Ok(self.evaluate_normalized(norm).verdict == Ignored)
  }
}

///|
/// 检查目录遍历器是否应进入给定目录（用于扫描器剪枝加速）。
/// 在父目录剪枝模式下，一旦目录被忽略即可安全跳过整棵子树；
/// 在扁平模式下，若后续存在任何否定规则，则仍需继续进入目录检查子文件。
pub fn RuleSet::should_enter_dir(
  self : RuleSet,
  dir_path : String,
) -> Result[Bool, PathError] {
  let norm = match self.options.normalize_entry(dir_path, is_dir=true) {
    Err(e) => return Err(e)
    Ok(p) => p
  }
  let decision = self.evaluate_normalized(norm)
  if decision.verdict == Included {
    return Ok(true)
  }
  if self.options.prune_ignored_dirs {
    return Ok(false)
  }
  // 扁平模式下，仅当规则集中完全没有否定规则时才能整棵剪枝
  for rule in self.rules {
    if rule.action == Include {
      return Ok(true)
    }
  }
  Ok(false)
}
