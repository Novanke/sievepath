///|
/// 路径校验与规范化错误类型。
#derive(Eq, Debug)
pub(all) enum PathError {
  EmptyPath
  NullByte
  ParentEscape(String)
}

///|
/// 将路径错误格式化为可读描述。
pub fn PathError::message(self : PathError) -> String {
  match self {
    EmptyPath => "path is empty or refers only to current directory"
    NullByte => "path contains NUL byte"
    ParentEscape(raw) => "path escapes repository root via '..': " + raw
  }
}

///|
/// 规范化后的 POSIX 相对路径表示。
#derive(Eq, Debug)
pub struct NormalizedPath {
  raw : String
  canonical : String
  segments : Array[String]
  is_dir : Bool
}

///|
/// 将 ASCII 大写字母折叠为小写（用于大小写不敏感路径匹配）。
fn fold_ascii_char(c : Char) -> Char {
  if c >= 'A' && c <= 'Z' {
    Int32::unsafe_to_char(c.to_int() + 32)
  } else {
    c
  }
}

///|
/// 按给定大小写敏感度比较两个字符是否相等。
fn chars_equal(a : Char, b : Char, case_sensitive : Bool) -> Bool {
  if case_sensitive {
    a == b
  } else {
    fold_ascii_char(a) == fold_ascii_char(b)
  }
}

///|
/// 按给定大小写敏感度比较两个路径段是否相等。
fn segment_equal(a : String, b : String, case_sensitive : Bool) -> Bool {
  if case_sensitive {
    return a == b
  }
  let ca = a.to_array()
  let cb = b.to_array()
  if ca.length() != cb.length() {
    return false
  }
  for i = 0; i < ca.length(); i = i + 1 {
    if !chars_equal(ca[i], cb[i], case_sensitive) {
      return false
    }
  }
  true
}

///|
/// 将路径段拼接为标准 POSIX 路径字符串。
pub fn join_segments(segments : Array[String]) -> String {
  let buf = StringBuilder()
  for i = 0; i < segments.length(); i = i + 1 {
    if i > 0 {
      buf.write_char('/')
    }
    buf.write_string(segments[i])
  }
  buf.to_string()
}

///|
/// 将路径字符串切分为规范化段序列，并检测 NUL 字节与越界 `..`。
fn parse_raw_segments(
  raw : String,
  backslash_separator~ : Bool,
) -> Result[(Array[String], Bool), PathError] {
  let chars = raw.to_array()
  for c in chars {
    if c == '\u{0000}' {
      return Err(NullByte)
    }
  }
  fn is_separator(c : Char) -> Bool {
    c == '/' || (backslash_separator && c == '\\')
  }
  let has_trailing_slash = if chars.length() > 0 {
    let last = chars[chars.length() - 1]
    is_separator(last)
  } else {
    false
  }

  let stack : Array[String] = []
  let current = StringBuilder()
  let mut has_token = false

  fn flush_token() -> Result[Unit, PathError] {
    if !has_token {
      return Ok(())
    }
    let seg = current.to_string()
    current.reset()
    has_token = false
    if seg == "" || seg == "." {
      return Ok(())
    }
    if seg == ".." {
      if stack.is_empty() {
        return Err(ParentEscape(raw))
      }
      let _ = stack.pop()
      return Ok(())
    }
    stack.push(seg)
    Ok(())
  }

  for c in chars {
    if is_separator(c) {
      match flush_token() {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    } else {
      current.write_char(c)
      has_token = true
    }
  }
  match flush_token() {
    Ok(_) => Ok((stack, has_trailing_slash))
    Err(e) => Err(e)
  }
}

///|
/// 将任意相对或跨平台路径规范化为标准 POSIX 相对路径。
/// 若路径以 `/` 或 `\` 结尾，将自动标记为目录。
pub fn normalize_path(
  raw : String,
  is_dir~ : Bool = false,
) -> Result[NormalizedPath, PathError] {
  EvalOptions::default().normalize_entry(raw, is_dir~)
}

///|
fn EvalOptions::normalize_entry(
  self : EvalOptions,
  raw : String,
  is_dir~ : Bool,
) -> Result[NormalizedPath, PathError] {
  match parse_raw_segments(raw, backslash_separator=self.backslash_separator) {
    Err(e) => Err(e)
    Ok((segments, has_trailing_slash)) => {
      if segments.is_empty() {
        return Err(EmptyPath)
      }
      Ok({
        raw,
        canonical: join_segments(segments),
        segments,
        is_dir: is_dir || has_trailing_slash,
      })
    }
  }
}

///|
/// 将规则文件的作用域目录规范化为路径段数组。
/// 空字符串、`.` 或 `/` 均表示仓库根目录（返回空数组）。
pub fn normalize_scope_dir(raw : String) -> Result[Array[String], PathError] {
  EvalOptions::default().normalize_scope(raw)
}

///|
fn EvalOptions::normalize_scope(
  self : EvalOptions,
  raw : String,
) -> Result[Array[String], PathError] {
  match parse_raw_segments(raw, backslash_separator=self.backslash_separator) {
    Err(e) => Err(e)
    Ok((segments, _)) => Ok(segments)
  }
}

///|
/// 返回当前路径从最外层到最近父目录的所有祖先目录（均为 `is_dir = true`）。
pub fn NormalizedPath::ancestors(
  self : NormalizedPath,
) -> Array[NormalizedPath] {
  let result : Array[NormalizedPath] = []
  if self.segments.length() <= 1 {
    return result
  }
  let acc : Array[String] = []
  for i = 0; i < self.segments.length() - 1; i = i + 1 {
    acc.push(self.segments[i])
    let seg_copy : Array[String] = []
    for s in acc {
      seg_copy.push(s)
    }
    let canonical = join_segments(seg_copy)
    result.push({ raw: canonical, canonical, segments: seg_copy, is_dir: true, })
  }
  result
}

///|
/// 计算当前路径相对于给定作用域目录的子路径。
/// 作用域目录内的规则文件只作用于其严格子路径，不包含该目录自身。
pub fn NormalizedPath::relative_to(
  self : NormalizedPath,
  scope_segments : Array[String],
  case_sensitive~ : Bool = true,
) -> NormalizedPath? {
  if scope_segments.is_empty() {
    return Some(self)
  }
  if self.segments.length() <= scope_segments.length() {
    return None
  }
  for i = 0; i < scope_segments.length(); i = i + 1 {
    if !segment_equal(self.segments[i], scope_segments[i], case_sensitive) {
      return None
    }
  }
  let sub : Array[String] = []
  for i = scope_segments.length(); i < self.segments.length(); i = i + 1 {
    sub.push(self.segments[i])
  }
  let canonical = join_segments(sub)
  Some({ raw: self.raw, canonical, segments: sub, is_dir: self.is_dir, })
}
