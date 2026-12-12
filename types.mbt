///|
/// 规则来源元数据，用于在归因和静态审计中精确定位到文件、作用域目录和行号。
#derive(Eq, Debug)
pub struct RuleSource {
  file : String
  scope_dir : String
  line : Int32
  raw_line : String
}

///|
/// 构造规则来源元数据。
pub fn RuleSource::new(
  file : String,
  scope_dir : String,
  line : Int32,
  raw_line : String,
) -> RuleSource {
  { file, scope_dir, line, raw_line, }
}

///|
/// 单条规则动作：忽略路径或通过 `!` 重新纳入路径。
#derive(Eq, Debug)
pub(all) enum RuleAction {
  Ignore
  Include
}

///|
/// 单次路径求值的最终裁定结果。
#derive(Eq, Debug)
pub(all) enum Verdict {
  Included
  Ignored
}

///|
/// 规则集求值策略配置。
#derive(Eq, Debug)
pub struct EvalOptions {
  prune_ignored_dirs : Bool
  case_sensitive : Bool
  priv backslash_separator : Bool
}

///|
/// 默认求值策略：开启父目录剪枝且区分大小写（符合标准 Git 语义）。
pub fn EvalOptions::default() -> EvalOptions {
  EvalOptions::new()
}

///|
/// 构造自定义求值策略。
pub fn EvalOptions::new(
  prune_ignored_dirs~ : Bool = true,
  case_sensitive~ : Bool = true,
) -> EvalOptions {
  { prune_ignored_dirs, case_sensitive, backslash_separator: true, }
}

///|
/// Treat only '/' as a separator when entries and rule scopes come from POSIX.
pub fn EvalOptions::with_posix_paths(self : EvalOptions) -> EvalOptions {
  { ..self, backslash_separator: false, }
}

///|
/// 单个规则文件及其作用域目录的输入描述。
#derive(Eq, Debug)
pub struct RuleFileInput {
  file : String
  scope_dir : String
  content : String
}

///|
/// 构造规则文件输入描述。
pub fn RuleFileInput::new(
  file : String,
  scope_dir : String,
  content : String,
) -> RuleFileInput {
  { file, scope_dir, content, }
}

///|
/// 单个规则文件的来源与作用域，文本可在解释时逐个读取。
#derive(Eq, Debug)
pub struct RuleFileLocation {
  file : String
  scope_dir : String
}

///|
pub fn RuleFileLocation::new(
  file : String,
  scope_dir : String,
) -> RuleFileLocation {
  { file, scope_dir, }
}

///|
/// 批量过滤或变更影响分析的路径输入项。
#derive(Eq, Debug)
pub struct PathEntry {
  path : String
  is_dir : Bool
}

///|
/// 构造路径条目，默认视为普通文件。
pub fn PathEntry::new(path : String, is_dir~ : Bool = false) -> PathEntry {
  { path, is_dir, }
}
