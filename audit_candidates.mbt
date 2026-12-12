///|
/// 每个作用域独立建树。锚定规则放在最长连续字面前缀处，
/// 没有固定前缀的规则放在根节点。非锚定的单段字面模式按末段查找。
priv struct DirectoryCandidates {
  children : Map[(Int32, String), Int32]
  buckets : Array[Array[Int32]]
  basenames : Map[String, Array[Int32]]
}

///|
priv enum DirectoryLookup {
  Probing(Int32)
  Indexed(DirectoryCandidates)
}

///|
/// 先直接处理少量不同目录，避免为大量共享父目录的反选索引整组规则。
fn AuditScopes::directory_candidates(
  self : AuditScopes,
  scope : Int32,
  rules : Array[CompiledRule],
) -> DirectoryCandidates? {
  let group = self.groups[scope]
  if group.length() < 32 {
    return None
  }
  match self.candidates.get(scope).unwrap_or(Probing(0)) {
    Indexed(index) => return Some(index)
    Probing(count) if count < 4 => {
      self.candidates[scope] = Probing(count + 1)
      return None
    }
    Probing(_) => ()
  }
  let index : DirectoryCandidates = {
    children: Map([]),
    buckets: [[]],
    basenames: Map([]),
  }
  for i in group {
    let rule = rules[i]
    let pattern = rule.git_byte_segments.unwrap_or(rule.segments)
    if !rule.anchored && pattern.length() == 1 {
      if literal_segment_text(pattern[0]) is Some(name) {
        let key = audit_match_key(name, self.case_sensitive)
        match index.basenames.get(key) {
          Some(bucket) => bucket.push(i)
          None => index.basenames[key] = [i]
        }
      } else {
        index.buckets[0].push(i)
      }
      continue
    }
    let mut node = 0
    for segment in pattern {
      guard literal_segment_text(segment) is Some(name) else { break }
      let key = (node, audit_match_key(name, self.case_sensitive))
      node = match index.children.get(key) {
        Some(child) => child
        None => {
          let child = index.buckets.length()
          index.buckets.push([])
          index.children[key] = child
          child
        }
      }
    }
    index.buckets[node].push(i)
  }
  self.candidates[scope] = Indexed(index)
  Some(index)
}

///|
/// 与 Git 模式的匹配器使用相同的 UTF-8 字节和 ASCII 大小写策略。
fn directory_key(name : String, case_sensitive : Bool) -> String {
  let units = if has_non_ascii(name) {
    String::from_iter(utf8_matching_units(name))
  } else {
    name
  }
  audit_match_key(units, case_sensitive)
}

///|
fn last_directory_match(
  bucket : Array[Int32],
  rules : Array[CompiledRule],
  path : ArrayView[String],
  case_sensitive : Bool,
  winner : Int32,
) -> Int32 {
  for j = bucket.length() - 1; j >= 0; j = j - 1 {
    let i = bucket[j]
    if i <= winner {
      break
    }
    if rules[i].match_relative(
        path,
        is_dir=true,
        case_sensitive~,
        gitignore=true,
      ) {
      return i
    }
  }
  winner
}

///|
/// 路径一定是作用域的严格子路径。不同候选组按原始规则下标竞争。
fn DirectoryCandidates::last_match(
  self : DirectoryCandidates,
  rules : Array[CompiledRule],
  path : ArrayView[String],
  case_sensitive : Bool,
  previous : Int32,
) -> Int32 {
  let mut winner = previous
  if !self.basenames.is_empty() {
    let key = directory_key(path[path.length() - 1], case_sensitive)
    if self.basenames.get(key) is Some(bucket) {
      winner = last_directory_match(bucket, rules, path, case_sensitive, winner)
    }
  }
  let mut node = 0
  for name in path {
    let key = (node, directory_key(name, case_sensitive))
    guard self.children.get(key) is Some(child) else { break }
    node = child
    winner = last_directory_match(
      self.buckets[node],
      rules,
      path,
      case_sensitive,
      winner,
    )
  }
  last_directory_match(self.buckets[0], rules, path, case_sensitive, winner)
}
