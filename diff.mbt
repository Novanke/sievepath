///|
/// 单条路径在规则变更前后的裁定差异。
#derive(Eq, Debug)
pub struct PathImpact {
  path : String
  is_dir : Bool
  before : PathDecision
  after : PathDecision
}

///|
/// 规则变更影响分析报告。
#derive(Eq, Debug)
pub struct ImpactReport {
  total_entries : Int32
  newly_ignored : Array[PathImpact]
  newly_included : Array[PathImpact]
  unchanged_included : Int32
  unchanged_ignored : Int32
  invalid_paths : Array[(String, PathError)]
}

///|
/// 判断变更前后的规则集是否在待测路径集上产生了任何裁定差异。
pub fn ImpactReport::has_changes(self : ImpactReport) -> Bool {
  !self.newly_ignored.is_empty() || !self.newly_included.is_empty()
}

///|
/// 对比两套规则集在给定路径条目列表上的裁定差异。
/// 两套规则集各自规范化输入，变更条目使用变更前的路径标识。
pub fn compare_rulesets(
  before : RuleSet,
  after : RuleSet,
  entries : Array[PathEntry],
) -> ImpactReport {
  let newly_ignored : Array[PathImpact] = []
  let newly_included : Array[PathImpact] = []
  let invalid_paths : Array[(String, PathError)] = []
  let mut unchanged_included = 0
  let mut unchanged_ignored = 0
  let same_separators = before.options.backslash_separator ==
    after.options.backslash_separator

  for entry in entries {
    let before_path = match
      before.options.normalize_entry(entry.path, is_dir=entry.is_dir) {
      Ok(path) => path
      Err(err) => {
        invalid_paths.push((entry.path, err))
        continue
      }
    }
    let after_path = if same_separators {
      before_path
    } else {
      match after.options.normalize_entry(entry.path, is_dir=entry.is_dir) {
        Ok(path) => path
        Err(err) => {
          invalid_paths.push((entry.path, err))
          continue
        }
      }
    }
    let d_before = before.evaluate_normalized(before_path)
    let d_after = after.evaluate_normalized(after_path)
    match (d_before.verdict, d_after.verdict) {
      (Included, Ignored) =>
        newly_ignored.push({
          path: before_path.canonical,
          is_dir: before_path.is_dir,
          before: d_before,
          after: d_after,
        })
      (Ignored, Included) =>
        newly_included.push({
          path: before_path.canonical,
          is_dir: before_path.is_dir,
          before: d_before,
          after: d_after,
        })
      (Included, Included) => unchanged_included = unchanged_included + 1
      (Ignored, Ignored) => unchanged_ignored = unchanged_ignored + 1
    }
  }
  {
    total_entries: entries.length(),
    newly_ignored,
    newly_included,
    unchanged_included,
    unchanged_ignored,
    invalid_paths,
  }
}

///|
/// 使用字符串路径数组对比两套规则集的影响差异（末尾带 `/` 视为目录）。
pub fn compare_rulesets_paths(
  before : RuleSet,
  after : RuleSet,
  paths : Array[String],
) -> ImpactReport {
  let entries : Array[PathEntry] = []
  for p in paths {
    entries.push(PathEntry::new(p))
  }
  compare_rulesets(before, after, entries)
}
