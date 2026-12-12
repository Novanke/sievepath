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
/// 影响报告分组计数，可以独立于路径明细累计。
#derive(Eq, Debug)
pub(all) struct ImpactCounts {
  total_entries : Int32
  unchanged_included : Int32
  unchanged_ignored : Int32
  newly_ignored : Int32
  newly_included : Int32
}

///|
pub fn ImpactReport::counts(self : ImpactReport) -> ImpactCounts {
  {
    total_entries: self.total_entries,
    unchanged_included: self.unchanged_included,
    unchanged_ignored: self.unchanged_ignored,
    newly_ignored: self.newly_ignored.length(),
    newly_included: self.newly_included.length(),
  }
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
  let reuse_parents = entries.length() > 1
  let before_parents = if reuse_parents && before.options.prune_ignored_dirs {
    Some(Map([]))
  } else {
    None
  }
  let after_parents = if reuse_parents && after.options.prune_ignored_dirs {
    Some(Map([]))
  } else {
    None
  }

  for index, entry in entries.iter2() {
    // SDK callers may supply the entire path set in one call.
    if index > 0 && index % 512 == 0 {
      if before_parents is Some(cache) {
        cache.clear()
      }
      if after_parents is Some(cache) {
        cache.clear()
      }
    }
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
    let d_before = before.evaluate_with_parents(before_path, before_parents)
    let d_after = after.evaluate_with_parents(after_path, after_parents)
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
