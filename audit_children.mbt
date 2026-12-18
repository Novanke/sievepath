///|
/// Direct children of a known parent can be blocked as a group. A possible
/// reopening takes precedence over an earlier proof, even for a single child.
priv struct ChildCoverage {
  all : Map[Int32, Int32]
  exceptions : Map[Int32, Int32]
  subtree : Map[Int32, Int32]
  variable_depth : Map[Int32, Array[Int32]]
  variable_parent : Map[(Int32, Int32), Int32]
}

///|
/// Index only on demand. Fixed prefixes share the scope trie. For includes
/// whose parent cannot be pinned down, conservatively retain a veto by
/// scope and depth rather than guessing a concrete wildcard expansion.
fn AuditScopes::child_coverage(
  self : AuditScopes,
  rules : Array[CompiledRule],
) -> ChildCoverage {
  if self.coverage is Some(saved) {
    return saved
  }
  let index : ChildCoverage = {
    all: Map([]),
    exceptions: Map([]),
    subtree: Map([]),
    variable_depth: Map([]),
    variable_parent: Map([]),
  }
  let count = self.groups.length()
  for scope in 0..<count {
    let reopen : Array[Int32] = []
    for i in self.groups[scope] {
      let rule = rules[i]
      if !self.case_sensitive && rule.escaped_upper {
        continue
      }
      let pattern = rule.segments
      let last = pattern.length() - 1
      let broad = match pattern[last] {
        GlobStar => true
        Segment(atoms) => atoms.length() == 1 && atoms[0] == AnySeq
      }
      if rule.action == Ignore && !broad {
        continue
      }
      if !rule.anchored && rule.action == Ignore {
        index.subtree[scope] = i
        continue
      }
      if rule.action == Include &&
        (!rule.anchored || pattern.contains(GlobStar)) {
        // Recursive patterns cannot reopen directories shallower than
        // their mandatory segments. A trailing /** consumes one more.
        let mut minimum = 0
        for segment in pattern {
          if segment != GlobStar {
            minimum += 1
          }
        }
        if pattern[last] == GlobStar {
          minimum += 1
        }
        while reopen.length() < minimum {
          reopen.push(-1)
        }
        reopen[minimum - 1] = i
        continue
      }
      let mut parent = scope
      for j in 0..<last {
        guard literal_segment_text(pattern[j]) is Some(name) else {
          parent = -1
          break
        }
        parent = self.child(parent, name)
      }
      if parent < 0 {
        if rule.action == Include {
          index.variable_parent[(scope, pattern.length())] = i
        }
        continue
      }
      let bucket = if rule.action == Ignore {
        index.all
      } else {
        index.exceptions
      }
      // Rules in distinct scopes can refer to the same absolute parent.
      if i > bucket.get(parent).unwrap_or(-1) {
        bucket[parent] = i
      }
    }
    if !reopen.is_empty() {
      for j in 1..<reopen.length() {
        if reopen[j - 1] > reopen[j] {
          reopen[j] = reopen[j - 1]
        }
      }
      index.variable_depth[scope] = reopen
    }
  }
  self.coverage = Some(index)
  index
}

///|
/// Only a mandatory, single-segment wildcard can prove a missing parent.
/// A recursive ** can consume zero directories.
fn AuditScopes::blocked_children(
  self : AuditScopes,
  rules : Array[CompiledRule],
  parent : Int32,
) -> RuleSource? {
  let index = self.child_coverage(rules)
  let mut blocker = index.all.get(parent).unwrap_or(-1)
  let mut exception = index.exceptions.get(parent).unwrap_or(-1)
  let mut scope = parent
  let mut depth = 1
  while scope >= 0 {
    if index.subtree.get(scope) is Some(i) && i > blocker {
      blocker = i
    }
    if index.variable_depth.get(scope) is Some(reopen) {
      let limit = if depth < reopen.length() { depth } else { reopen.length() }
      if reopen[limit - 1] > exception {
        exception = reopen[limit - 1]
      }
    }
    if index.variable_parent.get((scope, depth)) is Some(i) && i > exception {
      exception = i
    }
    scope = self.parents[scope]
    depth += 1
  }
  if blocker > exception {
    Some(rules[blocker].source)
  } else {
    None
  }
}
