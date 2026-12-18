///|
/// 静态审计诊断严重级别。
#derive(Eq, Debug)
pub(all) enum AuditSeverity {
  Error
  Warning
  Info
}

///|
/// 静态审计发现类型。
#derive(Eq, Debug)
pub(all) enum AuditKind {
  SyntaxError
  UnreachableNegation
  ShadowedRule
  DuplicateRule
  RedundantNegation
  BroadWildcard
  BackslashPathSeparator
}

///|
/// 单条静态审计诊断条目。
#derive(Eq, Debug)
pub struct AuditFinding {
  severity : AuditSeverity
  kind : AuditKind
  source : RuleSource
  related_source : RuleSource?
  message : String
  suggestion : String
}

///|
/// 规则集静态审计完整报告。
#derive(Eq, Debug)
pub struct AuditReport {
  rule_count : Int32
  error_count : Int32
  warning_count : Int32
  info_count : Int32
  findings : Array[AuditFinding]
}

///|
/// 判断规则集审计报告是否包含任何错误级问题（适合作为 CI 门禁判定）。
pub fn AuditReport::has_errors(self : AuditReport) -> Bool {
  self.error_count > 0
}

///|
/// 尝试将单个模式段提取为精确字面字符串（若含通配符或字符类则返回 `None`）。
fn literal_segment_text(seg : PatternSegment) -> String? {
  match seg {
    GlobStar => None
    Segment(atoms) => {
      if atoms.is_empty() {
        return None
      }
      let buf = StringBuilder()
      for atom in atoms {
        match atom {
          Literal(c) => buf.write_char(c)
          _ => return None
        }
      }
      Some(buf.to_string())
    }
  }
}

///|
/// 只有严格祖先作用域内的规则可以匹配目录。每个作用域从后向前找，
/// 用原始规则下标在作用域之间确定最终生效的规则，无需构建解释链。
fn AuditScopes::directory_blocker(
  self : AuditScopes,
  rules : Array[CompiledRule],
  parent : Int32,
  path : Array[String],
) -> RuleSource? {
  let mut winner = -1
  let mut scope = parent
  let mut depth = path.length() - 1
  while scope >= 0 {
    let group = self.groups[scope]
    if !group.is_empty() && group[group.length() - 1] > winner {
      let relative = path.exact_view(start=depth)
      winner = match self.directory_candidates(scope, rules) {
        None =>
          last_directory_match(
            group,
            rules,
            relative,
            self.case_sensitive,
            winner,
          )
        Some(index) =>
          index.last_match(rules, relative, self.case_sensitive, winner)
      }
    }
    scope = self.parents[scope]
    depth -= 1
  }
  if winner >= 0 && rules[winner].action == Ignore {
    Some(rules[winner].source)
  } else {
    None
  }
}

///|
/// 作用域和锚定模式的字面前缀共用目录索引。缓存只在本次审计内有效，
/// 保留每条反选自己的路径拼写，遇到首个被忽略的目录即停止。
fn AuditScopes::first_blocker(
  self : AuditScopes,
  rules : Array[CompiledRule],
  rule : CompiledRule,
  cache : Map[Int32, RuleSource?],
) -> (String, RuleSource, Bool)? {
  let path : Array[String] = []
  let mut parent = 0
  let scope_depth = rule.scope_segments.length()
  let literal_limit = if rule.anchored && rule.segments.length() > 1 {
    rule.segments.length() - 1
  } else {
    0
  }
  for depth in 0..<(scope_depth + literal_limit) {
    let name = if depth < scope_depth {
      rule.scope_segments[depth]
    } else {
      guard literal_segment_text(rule.segments[depth - scope_depth])
        is Some(name) else {
        if rule.segments[depth - scope_depth] != GlobStar &&
          self.blocked_children(rules, parent) is Some(source) {
          path.push("*")
          return Some((join_segments(path), source, true))
        }
        break
      }
      name
    }
    path.push(name)
    let child = self.child(parent, name)
    let blocker = match cache.get(child) {
      Some(saved) => saved
      None => {
        let source = self.directory_blocker(rules, parent, path)
        cache[child] = source
        source
      }
    }
    if blocker is Some(source) {
      return Some((join_segments(path), source, false))
    }
    parent = child
  }
  None
}

///|
/// 判断某条规则是否为匹配作用域内所有条目的全通配模式（如 `*`、`**`、`/**`）。
fn is_universal_wildcard(rule : CompiledRule) -> Bool {
  if rule.segments.length() != 1 {
    return false
  }
  match rule.segments[0] {
    GlobStar => true
    Segment(atoms) =>
      !rule.anchored && atoms.length() == 1 && atoms[0] == AnySeq
  }
}

///|
/// 剥离规范化模式末尾用于表示目录限定的 `/`，便于比较模式体是否等价。
fn pattern_body_without_dir_flag(rule : CompiledRule) -> String {
  if !rule.dir_only {
    return rule.normalized_pattern
  }
  let chars = rule.normalized_pattern.to_array()
  if chars.is_empty() {
    return ""
  }
  let buf = StringBuilder()
  for i = 0; i < chars.length() - 1; i = i + 1 {
    buf.write_char(chars[i])
  }
  buf.to_string()
}

///|
/// 对规则集执行全面静态审计，检测语法错误、不可达否定规则、遮蔽/重复死规则、
/// 无前置忽略的冗余否定、无白名单兜底的全通配规则以及反斜杠路径分隔符隐患。
pub fn RuleSet::audit(self : RuleSet) -> AuditReport {
  let findings : Array[AuditFinding] = []

  // 1. 编译期收集的语法错误
  for issue in self.parse_issues {
    findings.push({
      severity: Error,
      kind: SyntaxError,
      source: issue.source,
      related_source: None,
      message: "syntax error: " + issue.error.message(),
      suggestion: "fix the pattern syntax so this rule can be compiled and evaluated",
    })
  }

  let n = self.rules.length()
  let (scope_ids, scopes) = AuditScopes::build(
    self.rules,
    self.options.case_sensitive,
  )
  let index = AuditIndex::build(
    self.rules,
    scope_ids,
    scopes,
    gitignore=self.options.prune_ignored_dirs,
  )
  let blockers : Map[Int32, RuleSource?] = Map([])
  for i = 0; i < n; i = i + 1 {
    let rule = self.rules[i]

    // 2. 反斜杠路径分隔符可移植性提示
    if rule.has_backslash_hint {
      findings.push({
        severity: Warning,
        kind: BackslashPathSeparator,
        source: rule.source,
        related_source: None,
        message: "pattern contains backslash before a non-meta character and is parsed as an escape rather than a path separator",
        suggestion: "replace '\\' with POSIX '/' for directory separators",
      })
    }

    // 3. 父目录剪枝模式下的不可达否定规则检测
    if self.options.prune_ignored_dirs &&
      rule.action == Include &&
      scopes.first_blocker(self.rules, rule, blockers)
      is Some((directory, source, wildcard)) {
      findings.push({
        severity: Error,
        kind: UnreachableNegation,
        source: rule.source,
        related_source: Some(source),
        message: if wildcard {
          "negation rule cannot re-include paths because every directory matching '" +
          directory +
          "' is ignored under directory pruning"
        } else {
          "negation rule cannot re-include paths because ancestor directory '" +
          directory +
          "' is ignored under directory pruning"
        },
        suggestion: if wildcard {
          "reopen the intended child directories before re-including their files"
        } else {
          "ignore contents instead of the directory itself (e.g. '" +
          directory +
          "/*') or unignore '" +
          directory +
          "/' before this rule"
        },
      })
    }

    // 4. 无前置忽略规则的冗余否定检测
    if index.redundant[i] {
      findings.push({
        severity: Info,
        kind: RedundantNegation,
        source: rule.source,
        related_source: None,
        message: "negation rule has no preceding ignore rule in covering scopes",
        suggestion: "remove this negation rule or move it after the ignore rule it is meant to override",
      })
    }

    // 5. 无后续白名单兜底的全匹配忽略规则警告
    if index.broad[i] {
      findings.push({
        severity: Warning,
        kind: BroadWildcard,
        source: rule.source,
        related_source: None,
        message: "universal wildcard ignores every path in scope without any subsequent '!' allowlist rule",
        suggestion: "narrow the pattern or add explicit '!' negation rules for files that must stay tracked",
      })
    }

    // 6. 同一模式再次出现时，中间的其他模式可能改变匹配结果，应保留后一次。
    let previous = index.duplicates[i]
    if previous >= 0 {
      findings.push({
        severity: Warning,
        kind: DuplicateRule,
        source: rule.source,
        related_source: Some(self.rules[previous].source),
        message: if previous + 1 == i {
          "duplicate rule repeats an earlier active rule in the same scope"
        } else {
          "rule repeats an earlier rule in the same scope after intervening rules"
        },
        suggestion: if previous + 1 == i {
          "remove the duplicate line to keep the rule set concise"
        } else {
          "keep this later rule and review the earlier occurrence for removal because intervening rules may change the result"
        },
      })
    }

    // 7. 检查当前规则是否被后续同作用域的更宽泛或反向同名规则完全遮蔽
    let shadow = index.shadows[i]
    if shadow >= 0 {
      let source = self.rules[shadow].source
      findings.push({
        severity: Warning,
        kind: ShadowedRule,
        source: rule.source,
        related_source: Some(source),
        message: "rule is completely shadowed by a later rule in the same scope",
        suggestion: "reorder or remove this shadowed rule because later line " +
        source.line.to_string() +
        " always overrides it",
      })
    }
  }

  let mut error_count = 0
  let mut warning_count = 0
  let mut info_count = 0
  for f in findings {
    match f.severity {
      Error => error_count = error_count + 1
      Warning => warning_count = warning_count + 1
      Info => info_count = info_count + 1
    }
  }
  { rule_count: n, error_count, warning_count, info_count, findings, }
}
