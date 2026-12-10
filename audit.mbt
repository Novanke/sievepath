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
/// 比较两个作用域路径段数组是否相同。
fn scopes_equal(
  a : Array[String],
  b : Array[String],
  case_sensitive : Bool,
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if !segment_equal(a[i], b[i], case_sensitive) {
      return false
    }
  }
  true
}

///|
/// 判断作用域 `outer` 是否覆盖作用域 `inner`（即 `outer` 是 `inner` 的前缀或相等）。
fn scope_covers(
  outer : Array[String],
  inner : Array[String],
  case_sensitive : Bool,
) -> Bool {
  if outer.length() > inner.length() {
    return false
  }
  for i = 0; i < outer.length(); i = i + 1 {
    if !segment_equal(outer[i], inner[i], case_sensitive) {
      return false
    }
  }
  true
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
/// 提取否定规则所依赖的确定性祖先目录链（包括规则自身所在的作用域目录链，
/// 以及锚定模式开头连续出现的纯字面目录段）。
fn deterministic_ancestor_dirs(rule : CompiledRule) -> Array[NormalizedPath] {
  let dirs : Array[NormalizedPath] = []
  let acc : Array[String] = []

  // 1. 规则文件所在作用域目录的每一层（包括作用域目录自身）
  for s in rule.scope_segments {
    acc.push(s)
    let seg_copy : Array[String] = []
    for item in acc {
      seg_copy.push(item)
    }
    let canonical = join_segments(seg_copy)
    dirs.push({ raw: canonical, canonical, segments: seg_copy, is_dir: true, })
  }

  // 2. 锚定规则开头除最后一段之外的连续纯字面目录段
  if rule.anchored && rule.segments.length() > 1 {
    for i = 0; i < rule.segments.length() - 1; i = i + 1 {
      match literal_segment_text(rule.segments[i]) {
        None => break
        Some(lit) => {
          acc.push(lit)
          let seg_copy : Array[String] = []
          for item in acc {
            seg_copy.push(item)
          }
          let canonical = join_segments(seg_copy)
          dirs.push({
            raw: canonical,
            canonical,
            segments: seg_copy,
            is_dir: true,
          })
        }
      }
    }
  }
  dirs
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
/// 判断同作用域的后续规则 `later` 是否在语义上完全包含先前的规则 `prev`。
fn rule_subsumes(
  later : CompiledRule,
  prev : CompiledRule,
  case_sensitive : Bool,
) -> Bool {
  if !scopes_equal(later.scope_segments, prev.scope_segments, case_sensitive) {
    return false
  }
  if later.dir_only && !prev.dir_only {
    return false
  }
  if is_universal_wildcard(later) {
    return true
  }
  let later_body = pattern_body_without_dir_flag(later)
  let prev_body = pattern_body_without_dir_flag(prev)
  segment_equal(later_body, prev_body, case_sensitive)
}

///|
/// 对规则集执行全面静态审计，检测语法错误、不可达否定规则、遮蔽/重复死规则、
/// 无前置忽略的冗余否定、无白名单兜底的全通配规则以及反斜杠路径分隔符隐患。
pub fn RuleSet::audit(self : RuleSet) -> AuditReport {
  let findings : Array[AuditFinding] = []
  let cs = self.options.case_sensitive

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
    if self.options.prune_ignored_dirs && rule.action == Include {
      let anc_dirs = deterministic_ancestor_dirs(rule)
      for anc in anc_dirs {
        let (anc_verdict, anc_reason, _) = self.eval_single_target(anc)
        if anc_verdict == Ignored {
          let blocker = match anc_reason {
            MatchedRule(_, src, _) => Some(src)
            _ => None
          }
          findings.push({
            severity: Error,
            kind: UnreachableNegation,
            source: rule.source,
            related_source: blocker,
            message: "negation rule cannot re-include paths because ancestor directory '" +
            anc.canonical +
            "' is ignored under directory pruning",
            suggestion: "ignore contents instead of the directory itself (e.g. '" +
            anc.canonical +
            "/*') or unignore '" +
            anc.canonical +
            "/' before this rule",
          })
          break
        }
      }
    }

    // 4. 无前置忽略规则的冗余否定检测
    if rule.action == Include {
      let mut has_prior_ignore = false
      for j = 0; j < i; j = j + 1 {
        let prev = self.rules[j]
        if prev.action == Ignore &&
          scope_covers(prev.scope_segments, rule.scope_segments, cs) {
          has_prior_ignore = true
          break
        }
      }
      if !has_prior_ignore {
        findings.push({
          severity: Info,
          kind: RedundantNegation,
          source: rule.source,
          related_source: None,
          message: "negation rule has no preceding ignore rule in covering scopes",
          suggestion: "remove this negation rule or move it after the ignore rule it is meant to override",
        })
      }
    }

    // 5. 无后续白名单兜底的全匹配忽略规则警告
    if rule.action == Ignore && !rule.dir_only && is_universal_wildcard(rule) {
      let mut has_later_include = false
      for k = i + 1; k < n; k = k + 1 {
        let later = self.rules[k]
        if later.action == Include &&
          scope_covers(rule.scope_segments, later.scope_segments, cs) {
          has_later_include = true
          break
        }
      }
      if !has_later_include {
        findings.push({
          severity: Warning,
          kind: BroadWildcard,
          source: rule.source,
          related_source: None,
          message: "universal wildcard ignores every path in scope without any subsequent '!' allowlist rule",
          suggestion: "narrow the pattern or add explicit '!' negation rules for files that must stay tracked",
        })
      }
    }

    // 6. 检查同作用域中紧邻之前的重复规则（忽略中间被相反动作切隔的情况）
    for j = i - 1; j >= 0; j = j - 1 {
      let prev = self.rules[j]
      if !scopes_equal(prev.scope_segments, rule.scope_segments, cs) {
        continue
      }
      if prev.normalized_pattern == rule.normalized_pattern &&
        prev.dir_only == rule.dir_only {
        if prev.action == rule.action {
          findings.push({
            severity: Warning,
            kind: DuplicateRule,
            source: rule.source,
            related_source: Some(prev.source),
            message: "duplicate rule repeats an earlier active rule in the same scope",
            suggestion: "remove the duplicate line to keep the rule set concise",
          })
        }
        break
      }
    }

    // 7. 检查当前规则是否被后续同作用域的更宽泛或反向同名规则完全遮蔽
    for k = i + 1; k < n; k = k + 1 {
      let later = self.rules[k]
      if rule_subsumes(later, rule, cs) {
        // 完全同模式同动作已由 DuplicateRule 在后一条上报，此处只报告被反向覆盖或被更宽规则遮蔽
        let is_exact_dup = later.action == rule.action &&
          later.dir_only == rule.dir_only &&
          later.normalized_pattern == rule.normalized_pattern
        if !is_exact_dup {
          findings.push({
            severity: Warning,
            kind: ShadowedRule,
            source: rule.source,
            related_source: Some(later.source),
            message: "rule is completely shadowed by a later rule in the same scope",
            suggestion: "reorder or remove this shadowed rule because later line " +
            later.source.line.to_string() +
            " always overrides it",
          })
          break
        }
      }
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
