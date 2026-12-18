///|
/// 将 ASCII 小写字母转为大写（用于字符区间大小写不敏感匹配）。
fn to_ascii_upper(c : Char) -> Char {
  if c >= 'a' && c <= 'z' {
    Int32::unsafe_to_char(c.to_int() - 32)
  } else {
    c
  }
}

///|
/// 判断单个字符是否命中字符类。
fn match_char_class(
  negated : Bool,
  items : Array[CharClassItem],
  ch : Char,
  case_sensitive : Bool,
  gitignore~ : Bool,
) -> Bool {
  let mut matched = false
  let ch_code = ch.to_int()
  let ch_lo = fold_ascii_char(ch).to_int()
  let ch_hi = to_ascii_upper(ch).to_int()
  for item in items {
    match item {
      Single(target) => {
        // Git folds the input byte before entering a bracket expression.
        // Singletons stay literal. Ranges below still test both cases.
        let hit = if gitignore && !case_sensitive {
          fold_ascii_char(ch) == target
        } else {
          chars_equal(ch, target, case_sensitive)
        }
        if hit {
          matched = true
          break
        }
      }
      Range(start, end) => {
        let lo = start.to_int()
        let hi = end.to_int()
        if case_sensitive {
          if ch_code >= lo && ch_code <= hi {
            matched = true
            break
          }
        } else if (ch_code >= lo && ch_code <= hi) ||
          (ch_lo >= lo && ch_lo <= hi) ||
          (ch_hi >= lo && ch_hi <= hi) {
          matched = true
          break
        }
      }
    }
  }
  if negated {
    !matched
  } else {
    matched
  }
}

///|
/// 使用滚动布尔动态规划（Thompson NFA 前沿）对单段模式进行线性空间、无回溯匹配。
/// 最坏时间复杂度严格为 O(|atoms| * |text|)，免疫指数级 ReDoS 回溯灾难。
pub fn match_segment_atoms(
  atoms : Array[SegmentAtom],
  text : String,
  case_sensitive~ : Bool = true,
) -> Bool {
  match_segment_in_mode(atoms, text, case_sensitive~, gitignore=false)
}

///|
fn has_non_ascii(text : String) -> Bool {
  text.iter().any(c => c > '\u{007F}')
}

///|
/// Keep each UTF-8 byte as one matching unit in the shared automaton.
fn utf8_matching_units(text : String) -> Iter[Char] {
  @utf8.encode(text.exact_view())
  .iter()
  .map(b => Int32::unsafe_to_char(b.to_int()))
}

///|
/// Check the literal suffix before paying for character decoding and DP.
/// ASCII occupies one unit in both the UTF-8 byte and Unicode paths.
fn match_ascii_literal_tail(
  atoms : Array[SegmentAtom],
  text : StringView,
  case_sensitive : Bool,
) -> Bool? {
  let mut atom_index = atoms.length() - 1
  let mut unit_index = text.length() - 1
  while atom_index >= 0 {
    match atoms[atom_index] {
      Literal(expected) if expected.to_int() <= 0x7f => {
        if unit_index < 0 {
          return Some(false)
        }
        let unit = text[unit_index].to_int()
        if unit > 0x7f ||
          !chars_equal(Int32::unsafe_to_char(unit), expected, case_sensitive) {
          return Some(false)
        }
        atom_index -= 1
        unit_index -= 1
      }
      _ => break
    }
  }
  if atom_index < 0 {
    Some(unit_index < 0)
  } else if atom_index == 0 && atoms[0] == AnySeq {
    Some(true)
  } else {
    None
  }
}

///|
fn match_segment_in_mode(
  atoms : Array[SegmentAtom],
  text : String,
  case_sensitive~ : Bool,
  gitignore~ : Bool,
) -> Bool {
  if match_ascii_literal_tail(atoms, text[:], case_sensitive) is Some(result) {
    return result
  }
  let m = atoms.length()
  let chars = if gitignore && has_non_ascii(text) {
    utf8_matching_units(text)
  } else {
    text.iter()
  }
  let mut dp = FixedArray::make(m + 1, false)
  let mut next = FixedArray::make(m + 1, false)
  dp[0] = true
  for j = 0; j < m; j = j + 1 {
    if dp[j] && atoms[j] == AnySeq {
      dp[j + 1] = true
    }
  }
  for c in chars {
    next.fill(false)
    for j = 0; j < m; j = j + 1 {
      if !dp[j] {
        continue
      }
      match atoms[j] {
        AnySeq => next[j] = true
        AnyChar => next[j + 1] = true
        Literal(expected) =>
          if chars_equal(c, expected, case_sensitive) {
            next[j + 1] = true
          }
        CharClass(negated, items) =>
          if match_char_class(negated, items, c, case_sensitive, gitignore~) {
            next[j + 1] = true
          }
      }
    }
    for j = 0; j < m; j = j + 1 {
      if next[j] && atoms[j] == AnySeq {
        next[j + 1] = true
      }
    }
    let previous = dp
    dp = next
    next = previous
  }
  dp[m]
}

///|
/// 使用滚动布尔动态规划对多段路径模式（含任意数量 `**`）进行无回溯匹配。
/// 最坏时间复杂度为 O(|pat_segs| * |path_segs| * 单个段匹配耗时)。
pub fn match_path_segments(
  pat_segs : Array[PatternSegment],
  path_segs : Array[String],
  case_sensitive~ : Bool = true,
) -> Bool {
  match_path_segment_view(
    pat_segs,
    path_segs.exact_view(),
    case_sensitive~,
    gitignore=false,
  )
}

///|
fn match_path_segment_view(
  pat_segs : Array[PatternSegment],
  path_segs : ArrayView[String],
  case_sensitive~ : Bool,
  gitignore~ : Bool,
) -> Bool {
  let m = pat_segs.length()
  let mut dp = FixedArray::make(m + 1, false)
  let mut next = FixedArray::make(m + 1, false)
  dp[0] = true
  for j = 0; j < m; j = j + 1 {
    if dp[j] && pat_segs[j] == GlobStar {
      dp[j + 1] = true
    }
  }
  for seg in path_segs {
    next.fill(false)
    for j = 0; j < m; j = j + 1 {
      if !dp[j] {
        continue
      }
      match pat_segs[j] {
        GlobStar => next[j] = true
        Segment(atoms) =>
          if match_segment_in_mode(atoms, seg, case_sensitive~, gitignore~) {
            next[j + 1] = true
          }
      }
    }
    for j = 0; j < m; j = j + 1 {
      if next[j] && pat_segs[j] == GlobStar {
        next[j + 1] = true
      }
    }
    let previous = dp
    dp = next
    next = previous
  }
  dp[m]
}

///|
/// 在已相对化至规则作用域的路径上判断单条规则是否命中。
pub fn CompiledRule::matches_relative(
  self : CompiledRule,
  rel_path : NormalizedPath,
  case_sensitive~ : Bool = true,
) -> Bool {
  self.match_relative(
    rel_path.segments.exact_view(),
    is_dir=rel_path.is_dir,
    case_sensitive~,
    gitignore=false,
  )
}

///|
fn CompiledRule::match_relative(
  self : CompiledRule,
  path_segments : ArrayView[String],
  is_dir~ : Bool,
  case_sensitive~ : Bool,
  gitignore~ : Bool,
) -> Bool {
  // In Git's folded mode an escaped uppercase literal is compared
  // verbatim to an already lowercased byte and can never match.
  if gitignore && !case_sensitive && self.escaped_upper {
    return false
  }
  if self.dir_only && !is_dir {
    return false
  }
  let pattern = if gitignore {
    self.git_byte_segments.unwrap_or(self.segments)
  } else {
    self.segments
  }
  if self.anchored {
    if gitignore && pattern.last() == Some(GlobStar) {
      if path_segments.is_empty() {
        return false
      }
      // 为末尾的 `/**` 保留一个路径段，其余段仍按原有 Glob 规则匹配。
      return match_path_segment_view(
        pattern,
        path_segments[:path_segments.length() - 1],
        case_sensitive~,
        gitignore~,
      )
    }
    return match_path_segment_view(
      pattern,
      path_segments,
      case_sensitive~,
      gitignore~,
    )
  }
  if pattern.length() == 1 {
    match pattern[0] {
      GlobStar => true
      Segment(atoms) => {
        let last = path_segments[path_segments.length() - 1]
        match_segment_in_mode(atoms, last, case_sensitive~, gitignore~)
      }
    }
  } else {
    match_path_segment_view(pattern, path_segments, case_sensitive~, gitignore~)
  }
}

///|
/// 在仓库完整路径上判断单条规则（含作用域过滤）是否命中。
pub fn CompiledRule::matches(
  self : CompiledRule,
  path : NormalizedPath,
  case_sensitive~ : Bool = true,
) -> Bool {
  self.match_scoped(path, case_sensitive~, gitignore=false)
}

///|
fn CompiledRule::match_scoped(
  self : CompiledRule,
  path : NormalizedPath,
  case_sensitive~ : Bool,
  gitignore~ : Bool,
) -> Bool {
  if !path.has_child_scope(self.scope_segments, case_sensitive~) {
    return false
  }
  self.match_relative(
    path.segments.exact_view(start=self.scope_segments.length()),
    is_dir=path.is_dir,
    case_sensitive~,
    gitignore~,
  )
}

///|
/// 单行 Glob 模式快速匹配入口：适合无需多文件级联的轻量路径匹配场景。
pub fn glob_match(
  pattern : String,
  path : String,
  is_dir~ : Bool = false,
  case_sensitive~ : Bool = true,
) -> Result[Bool, String] {
  let rule = match compile_rule(pattern) {
    Ok(r) => r
    Err(e) => return Err("invalid pattern: " + e.message())
  }
  let normalized = match normalize_path(path, is_dir~) {
    Ok(p) => p
    Err(e) => return Err("invalid path: " + e.message())
  }
  Ok(rule.matches(normalized, case_sensitive~))
}
