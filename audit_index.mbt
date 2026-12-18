///|
priv struct AuditIndex {
  duplicates : FixedArray[Int32]
  shadows : FixedArray[Int32]
  redundant : FixedArray[Bool]
  broad : FixedArray[Bool]
}

///|
fn audit_match_key(text : String, case_sensitive : Bool) -> String {
  if case_sensitive {
    return text
  }
  let folded = StringBuilder()
  for ch in text {
    folded.write_char(fold_ascii_char(ch))
  }
  folded.to_string()
}

///|
/// Intern each scope by its parent and next segment so scope equality and
/// covering-scope checks use the same ASCII case policy.
priv struct AuditScopes {
  parents : Array[Int32]
  groups : Array[Array[Int32]]
  children : Map[(Int32, String), Int32]
  case_sensitive : Bool
  mut coverage : ChildCoverage?
  candidates : Map[Int32, DirectoryLookup]
}

///|
fn AuditScopes::child(
  self : AuditScopes,
  parent : Int32,
  name : String,
) -> Int32 {
  let key = (parent, audit_match_key(name, self.case_sensitive))
  if self.children.get(key) is Some(id) {
    return id
  }
  let id = self.parents.length()
  self.parents.push(parent)
  self.groups.push([])
  self.children[key] = id
  id
}

///|
fn AuditScopes::build(
  rules : Array[CompiledRule],
  case_sensitive : Bool,
) -> (FixedArray[Int32], AuditScopes) {
  let scope_ids = FixedArray::make(rules.length(), 0)
  let scopes : AuditScopes = {
    parents: [-1],
    groups: [[]],
    children: Map([]),
    case_sensitive,
    coverage: None,
    candidates: Map([]),
  }
  for i, rule in rules {
    let mut scope = 0
    for segment in rule.scope_segments {
      scope = scopes.child(scope, segment)
    }
    scope_ids[i] = scope
    scopes.groups[scope].push(i)
  }
  (scope_ids, scopes)
}

///|
fn AuditIndex::index_scope_coverage(
  self : AuditIndex,
  rules : Array[CompiledRule],
  scope_ids : FixedArray[Int32],
  parents : Array[Int32],
) -> Unit {
  let seen_ignore = FixedArray::make(parents.length(), false)
  for i, rule in rules {
    let scope = scope_ids[i]
    match rule.action {
      Ignore => seen_ignore[scope] = true
      Include => {
        let mut covering = scope
        while covering >= 0 && !seen_ignore[covering] {
          covering = parents[covering]
        }
        self.redundant[i] = covering < 0
      }
    }
  }
  let seen_include = FixedArray::make(parents.length(), false)
  for i = rules.length() - 1; i >= 0; i = i - 1 {
    let rule = rules[i]
    let scope = scope_ids[i]
    if rule.action == Include {
      let mut covering = scope
      while covering >= 0 && !seen_include[covering] {
        seen_include[covering] = true
        covering = parents[covering]
      }
    } else if !rule.dir_only &&
      !seen_include[scope] &&
      is_universal_wildcard(rule) {
      self.broad[i] = true
    }
  }
}

///|
/// Rendered patterns lose escapes inside classes. Supplement the existing
/// text key with atom boundaries and class item types, without changing JSON.
/// Keep mixed range endpoints exact: folding [A-z] to [a-z] loses punctuation.
fn audit_class_shape(rule : CompiledRule, git_fold : Bool) -> String {
  if git_fold && rule.escaped_upper {
    return "escaped-upper"
  }
  if !rule.normalized_pattern.contains("[") {
    return ""
  }
  let shape = StringBuilder()
  for segment in rule.git_byte_segments.unwrap_or(rule.segments) {
    shape.write_char('/')
    match segment {
      GlobStar => shape.write_char('G')
      Segment(atoms) =>
        for atom in atoms {
          match atom {
            Literal(_) => shape.write_char('L')
            AnyChar => shape.write_char('?')
            AnySeq => shape.write_char('*')
            CharClass(negated, items) => {
              shape.write_char(if negated { '!' } else { '[' })
              for item in items {
                match item {
                  Single(c) => {
                    shape.write_char('S')
                    if git_fold {
                      shape.write_char(c)
                    }
                  }
                  Range(lo, hi) =>
                    if (lo >= 'A' && hi <= 'Z') || (lo >= 'a' && hi <= 'z') {
                      shape.write_char('R')
                    } else {
                      shape.write_char('M')
                      shape.write_char(lo)
                      shape.write_char(hi)
                    }
                }
              }
              shape.write_char(']')
            }
          }
        }
    }
  }
  shape.to_string()
}

///|
priv struct AuditCandidates {
  nearest : Int32
  distinct : Int32
}

///|
fn AuditCandidates::excluding_duplicate(
  self : AuditCandidates,
  rule : CompiledRule,
  rules : Array[CompiledRule],
) -> Int32 {
  if self.nearest >= 0 {
    let later = rules[self.nearest]
    if later.action == rule.action &&
      later.dir_only == rule.dir_only &&
      later.normalized_pattern == rule.normalized_pattern &&
      later.segments == rule.segments &&
      later.git_byte_segments == rule.git_byte_segments {
      return self.distinct
    }
  }
  self.nearest
}

///|
priv struct AuditSuccessors {
  any : AuditCandidates
  non_directory : AuditCandidates
}

///|
fn AuditSuccessors::for_rule(
  self : AuditSuccessors,
  dir_only : Bool,
) -> AuditCandidates {
  if dir_only {
    self.any
  } else {
    self.non_directory
  }
}

///|
fn AuditSuccessors::with_rule(
  self : AuditSuccessors,
  rules : Array[CompiledRule],
  index : Int32,
) -> AuditSuccessors {
  let rule = rules[index]
  {
    any: {
      nearest: index,
      distinct: self.any.excluding_duplicate(rule, rules),
    },
    non_directory: if rule.dir_only {
      self.non_directory
    } else {
      {
        nearest: index,
        distinct: self.non_directory.excluding_duplicate(rule, rules),
      }
    },
  }
}

///|
fn AuditIndex::index_scope_patterns(
  self : AuditIndex,
  rules : Array[CompiledRule],
  scope_rules : Array[Int32],
  case_sensitive : Bool,
  gitignore~ : Bool,
) -> Unit {
  let empty : AuditCandidates = { nearest: -1, distinct: -1, }
  let absent : AuditSuccessors = { any: empty, non_directory: empty, }
  let next_exact : Map[(String, Bool, String), Int32] = Map([])
  let next_pattern : Map[(String, String), AuditSuccessors] = Map([])
  let mut universal = absent
  for offset = scope_rules.length() - 1; offset >= 0; offset = offset - 1 {
    let i = scope_rules[offset]
    let rule = rules[i]
    // Reverse order assigns the immediate predecessor of each exact pattern.
    let shape = audit_class_shape(rule, gitignore && !case_sensitive)
    let exact = (rule.normalized_pattern, rule.dir_only, shape)
    if next_exact.get(exact) is Some(later) &&
      rules[later].action == rule.action {
      self.duplicates[later] = i
    }
    next_exact[exact] = i
    let key = (
      audit_match_key(pattern_body_without_dir_flag(rule), case_sensitive),
      shape,
    )
    let same_body = next_pattern.get(key).unwrap_or(absent)
    // Exact duplicates are reported on the later rule. Skip them when
    // choosing the earliest rule that actually produces a shadow diagnostic.
    let pattern_index = same_body
      .for_rule(rule.dir_only)
      .excluding_duplicate(rule, rules)
    let wildcard_index = universal
      .for_rule(rule.dir_only)
      .excluding_duplicate(rule, rules)
    self.shadows[i] = if wildcard_index < 0 ||
      (pattern_index >= 0 && pattern_index < wildcard_index) {
      pattern_index
    } else {
      wildcard_index
    }
    next_pattern[key] = same_body.with_rule(rules, i)
    if is_universal_wildcard(rule) {
      universal = universal.with_rule(rules, i)
    }
  }
}

///|
fn AuditIndex::build(
  rules : Array[CompiledRule],
  scope_ids : FixedArray[Int32],
  scopes : AuditScopes,
  gitignore~ : Bool,
) -> AuditIndex {
  let n = rules.length()
  let index : AuditIndex = {
    duplicates: FixedArray::make(n, -1),
    shadows: FixedArray::make(n, -1),
    redundant: FixedArray::make(n, false),
    broad: FixedArray::make(n, false),
  }
  index.index_scope_coverage(rules, scope_ids, scopes.parents)
  for scope_rules in scopes.groups {
    index.index_scope_patterns(
      rules,
      scope_rules,
      scopes.case_sensitive,
      gitignore~,
    )
  }
  index
}
