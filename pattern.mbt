///|
/// 字符类中的单个条目（单字符或闭区间）。
#derive(Eq, Debug)
pub(all) enum CharClassItem {
  Single(Char)
  Range(Char, Char)
}

///|
/// 单段模式中的词法单元。
#derive(Eq, Debug)
pub(all) enum SegmentAtom {
  Literal(Char)
  AnyChar
  AnySeq
  CharClass(Bool, Array[CharClassItem])
}

///|
/// 路径级模式段：普通通配段或跨目录通配符 `**`。
#derive(Eq, Debug)
pub(all) enum PatternSegment {
  GlobStar
  Segment(Array[SegmentAtom])
}

///|
/// 规则解析语法错误（含列偏移位置，基于 0 起始的字符索引）。
#derive(Eq, Debug)
pub(all) enum PatternError {
  EmptyPattern
  UnclosedCharClass(Int32)
  EmptyCharClass(Int32)
  InvalidCharRange(Int32, Char, Char)
  TrailingEscape(Int32)
}

///|
/// 将模式语法错误格式化为可读描述。
pub fn PatternError::message(self : PatternError) -> String {
  match self {
    EmptyPattern => "empty pattern after stripping modifiers"
    UnclosedCharClass(col) =>
      "unclosed character class '[' at column " + col.to_string()
    EmptyCharClass(col) =>
      "empty character class '[]' at column " + col.to_string()
    InvalidCharRange(col, start, end) =>
      "invalid reversed character range '" +
      start.to_string() +
      "-" +
      end.to_string() +
      "' at column " +
      col.to_string()
    TrailingEscape(col) =>
      "trailing backslash escape at column " + col.to_string()
  }
}

///|
/// 编译后的单条规则。
#derive(Eq, Debug)
pub struct CompiledRule {
  id : Int32
  source : RuleSource
  scope_segments : Array[String]
  action : RuleAction
  dir_only : Bool
  anchored : Bool
  normalized_pattern : String
  segments : Array[PatternSegment]
  has_backslash_hint : Bool
  priv git_byte_segments : Array[PatternSegment]?
  priv escaped_upper : Bool
}

///|
/// 解析单行忽略规则后的分类结果。
#derive(Eq, Debug)
pub(all) enum ParsedLine {
  Blank
  Comment
  Rule(CompiledRule)
  Invalid(RuleSource, PatternError)
}

///|
/// 判断某字符是否为需要反斜杠转义的常见 Glob / Ignore 特殊字符。
fn is_glob_escapable(c : Char) -> Bool {
  c == '*' ||
  c == '?' ||
  c == '[' ||
  c == ']' ||
  c == '\\' ||
  c == '#' ||
  c == '!' ||
  c == ' ' ||
  c == '\t' ||
  c == '-' ||
  c == '^'
}

///|
/// 剥离行尾的 `\r` 以及未转义的尾随空格。
fn strip_trailing_unescaped_spaces(raw : StringView) -> Array[Char] {
  let chars = raw.to_array()
  let mut end = chars.length()
  if end > 0 && chars[end - 1] == '\r' {
    end = end - 1
  }
  while end > 0 && chars[end - 1] == ' ' {
    // 统计该空格前连续反斜杠数量：奇数表示空格被转义，停止剥离
    let mut bs = 0
    let mut k = end - 2
    while k >= 0 && chars[k] == '\\' {
      bs = bs + 1
      k = k - 1
    }
    if bs % 2 == 1 {
      break
    }
    end = end - 1
  }
  chars.truncate(end)
  chars
}

///|
/// 检测字符数组中是否全为空白（空格或制表符）。
fn is_all_whitespace(chars : Array[Char]) -> Bool {
  for c in chars {
    if c != ' ' && c != '\t' {
      return false
    }
  }
  true
}

///|
/// Find the closing bracket of a named POSIX class inside a bracket expression.
fn posix_class_end(chars : Array[Char], start : Int32, end : Int32) -> Int32? {
  if start + 1 >= end || chars[start + 1] != ':' {
    return None
  }
  let mut cursor = start + 2
  while cursor < end && chars[cursor] != ']' && chars[cursor] != '[' {
    cursor = cursor + 1
  }
  if cursor < end &&
    chars[cursor] == ']' &&
    cursor > start + 2 &&
    chars[cursor - 1] == ':' {
    Some(cursor)
  } else {
    None
  }
}

///|
fn posix_class_items(name : String) -> Array[CharClassItem]? {
  match name {
    "alnum" => Some([Range('0', '9'), Range('A', 'Z'), Range('a', 'z')])
    "alpha" => Some([Range('A', 'Z'), Range('a', 'z')])
    "blank" => Some([Single(' '), Single('\t')])
    "cntrl" => Some([Range('\u{0000}', '\u{001F}'), Single('\u{007F}')])
    "digit" => Some([Range('0', '9')])
    "graph" => Some([Range('!', '~')])
    "lower" => Some([Range('a', 'z')])
    "print" => Some([Range(' ', '~')])
    "punct" =>
      Some([Range('!', '/'), Range(':', '@'), Range('[', '`'), Range('{', '~')])
    "space" => Some([Single('\t'), Single('\n'), Single('\r'), Single(' ')])
    "upper" => Some([Range('A', 'Z')])
    "xdigit" => Some([Range('0', '9'), Range('A', 'F'), Range('a', 'f')])
    _ => None
  }
}

///|
/// 校验单个模式段，需要编译时才保留词法单元。
fn scan_segment_atoms(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  output : Array[SegmentAtom]?,
  gitignore~ : Bool,
) -> Result[(Bool, Bool, Bool), PatternError] {
  let mut escaped_upper = false
  let mut has_bs_hint = false
  let mut has_posix_class = false
  let mut i = start
  while i < end {
    let c = chars[i]
    if c == '\\' {
      if i + 1 >= end {
        return Err(TrailingEscape(i))
      }
      let next = chars[i + 1]
      if gitignore && next >= 'A' && next <= 'Z' {
        escaped_upper = true
      }
      if !is_glob_escapable(next) {
        has_bs_hint = true
      }
      if output is Some(atoms) {
        atoms.push(Literal(next))
      }
      i = i + 2
    } else if c == '*' {
      // 合并连续 `*` 以保持词法表示规范且避免冗余状态
      if output is Some(atoms) &&
        (atoms.is_empty() || atoms[atoms.length() - 1] != AnySeq) {
        atoms.push(AnySeq)
      }
      i = i + 1
    } else if c == '?' {
      if output is Some(atoms) {
        atoms.push(AnyChar)
      }
      i = i + 1
    } else if c == '[' {
      let class_start = i
      i = i + 1
      if i >= end {
        return Err(UnclosedCharClass(class_start))
      }
      let mut negated = false
      if chars[i] == '!' || chars[i] == '^' {
        negated = true
        i = i + 1
      }
      let items : Array[CharClassItem] = []
      let mut closed = false
      let mut first_in_class = true
      let mut recognized = true
      while i < end {
        let ch = chars[i]
        if ch == ']' {
          if !first_in_class {
            closed = true
            i = i + 1
            break
          }
          // 若紧跟 `[` 或 `[!` 的 `]` 后方不再有闭合 `]`，则视为立即闭合的空字符类 `[]` / `[!]`
          let mut has_later_close = false
          let mut scan = i + 1
          while scan < end {
            if chars[scan] == '\\' {
              scan = scan + 2
              continue
            }
            if chars[scan] == ']' {
              has_later_close = true
              break
            }
            scan = scan + 1
          }
          if !has_later_close {
            closed = true
            i = i + 1
            break
          }
        }
        first_in_class = false
        if gitignore && ch == '[' {
          match posix_class_end(chars, i, end) {
            Some(close) => {
              let name = String::from_array(
                chars.exact_view(start=i + 2, end=close - 1),
              )
              match posix_class_items(name) {
                Some(members) => items.append(members)
                None => recognized = false
              }
              has_posix_class = true
              i = close + 1
              continue
            }
            None => ()
          }
        }
        let item_start_pos = i
        let first_char = if ch == '\\' {
          if i + 1 >= end {
            return Err(TrailingEscape(i))
          }
          let escaped = chars[i + 1]
          i = i + 2
          escaped
        } else {
          i = i + 1
          ch
        }
        // 检查是否为字符区间 `a-z`（排除 `-` 直接位于 `]` 前作为字面 `-` 的情况）
        if i + 1 < end && chars[i] == '-' && chars[i + 1] != ']' {
          i = i + 1 // 跳过 `-`
          let end_char = if chars[i] == '\\' {
            if i + 1 >= end {
              return Err(TrailingEscape(i))
            }
            let escaped = chars[i + 1]
            i = i + 2
            escaped
          } else {
            let ec = chars[i]
            i = i + 1
            ec
          }
          if first_char.to_int() > end_char.to_int() {
            return Err(InvalidCharRange(item_start_pos, first_char, end_char))
          }
          items.push(Range(first_char, end_char))
        } else {
          items.push(Single(first_char))
        }
      }
      if !closed {
        return Err(UnclosedCharClass(class_start))
      }
      if !recognized {
        // An unknown name makes the Git pattern match nothing, even if negated.
        if output is Some(atoms) {
          atoms.push(CharClass(false, []))
        }
      } else {
        if items.is_empty() {
          return Err(EmptyCharClass(class_start))
        }
        if output is Some(atoms) {
          atoms.push(CharClass(negated, items))
        }
      }
    } else {
      if output is Some(atoms) {
        atoms.push(Literal(c))
      }
      i = i + 1
    }
  }
  Ok((has_bs_hint, has_posix_class, escaped_upper))
}

///|
/// 将已编译的模式段渲染为规范化文本字符串（用于静态比较、归因展示与调试）。
fn render_pattern_segments(
  segments : Array[PatternSegment],
  anchored : Bool,
  dir_only : Bool,
  posix_segments : Map[Int32, String],
) -> String {
  let buf = StringBuilder()
  if anchored {
    buf.write_char('/')
  }
  for idx = 0; idx < segments.length(); idx = idx + 1 {
    if idx > 0 {
      buf.write_char('/')
    }
    match posix_segments.get(idx) {
      Some(source_segment) => {
        buf.write_string(source_segment)
        continue
      }
      None => ()
    }
    match segments[idx] {
      GlobStar => buf.write_string("**")
      Segment(atoms) =>
        for atom in atoms {
          match atom {
            Literal(c) => {
              if c == '*' || c == '?' || c == '[' || c == ']' || c == '\\' {
                buf.write_char('\\')
              }
              buf.write_char(c)
            }
            AnyChar => buf.write_char('?')
            AnySeq => buf.write_char('*')
            CharClass(negated, items) => {
              buf.write_char('[')
              if negated {
                buf.write_char('!')
              }
              for item in items {
                match item {
                  Single(c) => buf.write_char(c)
                  Range(a, b) => {
                    buf.write_char(a)
                    buf.write_char('-')
                    buf.write_char(b)
                  }
                }
              }
              buf.write_char(']')
            }
          }
        }
    }
  }
  if dir_only {
    buf.write_char('/')
  }
  buf.to_string()
}

///|
/// 解析单行 `.gitignore` / `.dockerignore` 风格规则并生成 `ParsedLine`。
pub fn parse_ignore_line(
  raw_line : String,
  id : Int32,
  source : RuleSource,
  scope_segments : Array[String],
) -> ParsedLine {
  parse_rule_line(raw_line, id, source, scope_segments, gitignore=false)
}

///|
fn parse_rule_line(
  raw_line : String,
  id : Int32,
  source : RuleSource,
  scope_segments : Array[String],
  gitignore~ : Bool,
) -> ParsedLine {
  let parsed = compile_rule_line(
    raw_line,
    id,
    source,
    scope_segments,
    gitignore~,
  )
  if gitignore && has_non_ascii(raw_line) && parsed is Rule(rule) {
    // Keep original strings for explanations and audit. Byte rules use the
    // same syntax, including escapes, before the matching automaton runs.
    let projected = String::from_iter(utf8_matching_units(raw_line))
    match compile_rule_line(projected, id, source, scope_segments, gitignore~) {
      Rule(bytes) => Rule({ ..rule, git_byte_segments: Some(bytes.segments), })
      other => other
    }
  } else {
    parsed
  }
}

///|
fn compile_rule_line(
  raw_line : String,
  id : Int32,
  source : RuleSource,
  scope_segments : Array[String],
  gitignore~ : Bool,
) -> ParsedLine {
  let pattern = {
    segments: [],
    posix_segments: Map([]),
    has_bs_hint: false,
    escaped_upper: false,
  }
  match scan_rule_line(raw_line[:], Some(pattern), gitignore~) {
    Ok(BlankSyntax) => Blank
    Ok(CommentSyntax) => Comment
    Ok(RuleSyntax(action, anchored, dir_only)) =>
      Rule({
        id,
        source,
        scope_segments,
        action,
        dir_only,
        anchored,
        normalized_pattern: render_pattern_segments(
          pattern.segments,
          anchored,
          dir_only,
          pattern.posix_segments,
        ),
        segments: pattern.segments,
        has_backslash_hint: pattern.has_bs_hint,
        git_byte_segments: None,
        escaped_upper: pattern.escaped_upper,
      })
    Err(error) => Invalid(source, error)
  }
}

///|
priv struct PatternOutput {
  segments : Array[PatternSegment]
  posix_segments : Map[Int32, String]
  mut has_bs_hint : Bool
  mut escaped_upper : Bool
}

///|
priv enum RuleLineSyntax {
  BlankSyntax
  CommentSyntax
  RuleSyntax(RuleAction, Bool, Bool)
}

///|
/// 使用与完整编译相同的语法，判断该行是否占用全局规则编号。
fn rule_line_has_id(raw_line : StringView, gitignore~ : Bool) -> Bool {
  if scan_rule_line(raw_line, None, gitignore~) is Ok(RuleSyntax(_, _, _)) {
    if !gitignore || !raw_line.iter().any(c => c > '\u{007F}') {
      return true
    }
    let text = raw_line.to_owned()
    let projected = String::from_iter(utf8_matching_units(text))
    scan_rule_line(projected[:], None, gitignore~) is Ok(RuleSyntax(_, _, _))
  } else {
    false
  }
}

///|
fn is_globstar_segment(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  gitignore~ : Bool,
) -> Bool {
  if end - start < 2 || (!gitignore && end - start != 2) {
    return false
  }
  for i in start..<end {
    if chars[i] != '*' {
      return false
    }
  }
  true
}

///|
fn scan_rule_line(
  raw_line : StringView,
  output : PatternOutput?,
  gitignore~ : Bool,
) -> Result[RuleLineSyntax, PatternError] {
  if raw_line.has_prefix("#") {
    return Ok(CommentSyntax)
  }
  let chars = strip_trailing_unescaped_spaces(raw_line)
  if chars.is_empty() || (!gitignore && is_all_whitespace(chars)) {
    return Ok(BlankSyntax)
  }

  let mut start = 0
  let mut action = Ignore
  if chars[0] == '!' {
    action = Include
    start = 1
  }
  if start >= chars.length() {
    return Err(EmptyPattern)
  }

  let mut end = chars.length()
  let mut dir_only = false
  while end > start && chars[end - 1] == '/' {
    if gitignore {
      // Git consumes only the final slash as the directory-only marker.
      dir_only = true
      end = end - 1
      break
    }
    let mut bs = 0
    let mut k = end - 2
    while k >= start && chars[k] == '\\' {
      bs = bs + 1
      k = k - 1
    }
    if bs % 2 == 1 {
      break
    }
    dir_only = true
    end = end - 1
  }
  if start >= end {
    return Err(EmptyPattern)
  }

  // 检测前导 `/` 并判断是否锚定
  let mut has_leading_slash = false
  while start < end && chars[start] == '/' {
    has_leading_slash = true
    start = start + 1
    if gitignore {
      break
    }
  }
  if start >= end {
    return Err(EmptyPattern)
  }

  // 按未转义的 `/` 切分为原始段范围（跳过字符类 `[...]` 内的字符，并在字符类外切分）
  let raw_ranges : Array[(Int32, Int32)] = []
  let mut seg_start = start
  let mut in_class = false
  let mut has_internal_slash = false
  let mut i = start
  while i < end {
    let c = chars[i]
    if c == '\\' {
      if i + 1 >= end {
        return Err(TrailingEscape(i))
      }
      if gitignore && chars[i + 1] == '/' {
        has_internal_slash = true
        if !in_class {
          raw_ranges.push((seg_start, i))
          seg_start = i + 2
        }
      }
      i = i + 2
      continue
    }
    // Git anchors on any slash, even a class member, without splitting the class.
    if gitignore && in_class && c == '/' {
      has_internal_slash = true
    }
    if gitignore && in_class && c == '[' {
      match posix_class_end(chars, i, end) {
        Some(close) => {
          i = close + 1
          continue
        }
        None => ()
      }
    }
    if !in_class && c == '[' {
      in_class = true
      i = i + 1
      if i < end && (chars[i] == '!' || chars[i] == '^') {
        i = i + 1
      }
      if i < end && chars[i] == ']' {
        i = i + 1
      }
      continue
    }
    if in_class && c == ']' {
      in_class = false
      i = i + 1
      continue
    }
    if !in_class && c == '/' {
      has_internal_slash = true
      if gitignore || i > seg_start {
        raw_ranges.push((seg_start, i))
      }
      seg_start = i + 1
    }
    i = i + 1
  }
  if gitignore || end > seg_start {
    raw_ranges.push((seg_start, end))
  }
  if raw_ranges.is_empty() {
    return Err(EmptyPattern)
  }

  for range in raw_ranges {
    let (s, e) = range
    if is_globstar_segment(chars, s, e, gitignore~) {
      // Git's zero-directory shortcut requires a literal slash after the stars.
      // With an escaped separator, consume one segment before allowing more.
      if gitignore && e < end && chars[e] == '\\' && output is Some(pattern) {
        pattern.segments.push(Segment([AnySeq]))
      }
      if output is Some(pattern) && pattern.segments.last() != Some(GlobStar) {
        pattern.segments.push(GlobStar)
      }
    } else {
      let atoms = if output is Some(_) { Some([]) } else { None }
      match scan_segment_atoms(chars, s, e, atoms, gitignore~) {
        Err(err) => return Err(err)
        Ok((bs_hint, has_posix_class, escaped_upper)) =>
          if output is Some(pattern) && atoms is Some(items) {
            pattern.has_bs_hint = pattern.has_bs_hint || bs_hint
            pattern.escaped_upper = pattern.escaped_upper || escaped_upper
            if has_posix_class {
              // Keep the named spelling instead of displaying expanded control bytes.
              pattern.posix_segments[pattern.segments.length()] = String::from_array(
                chars.exact_view(start=s, end=e),
              )
            }
            pattern.segments.push(Segment(items))
          }
      }
    }
  }

  Ok(RuleSyntax(action, has_leading_slash || has_internal_slash, dir_only))
}

///|
/// 便捷编译单条独立 Glob / Ignore 规则（默认根目录作用域）。
pub fn compile_rule(pattern : String) -> Result[CompiledRule, PatternError] {
  let src = RuleSource::new("<inline>", "", 1, pattern)
  match parse_ignore_line(pattern, 0, src, []) {
    Rule(rule) => Ok(rule)
    Invalid(_, err) => Err(err)
    Blank | Comment => Err(EmptyPattern)
  }
}
