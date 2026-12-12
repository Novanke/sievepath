///|
fn diff_change(entries : Array[Json], path : String) -> Map[String, Json] {
  for entry in entries {
    if entry is Object(change) && change.get("path") == Some(Json::string(path)) {
      guard change.get("is_dir") == Some(Json::boolean(false)) else {
        abort("Expected a file in diff report: \{path}")
      }
      return change
    }
  }
  abort("Missing path in diff report: \{path}")
}

///|
fn validate_diff_trace(
  decision : Json?,
  verdict : String,
  reason_kind : String,
  rule~ : (Int32, String, String)? = None,
) -> Unit {
  guard decision is Some(Object(fields)) &&
    fields.get("verdict") == Some(Json::string(verdict)) &&
    fields.get("reason") is Some(Object(reason)) &&
    reason.get("kind") == Some(Json::string(reason_kind)) &&
    fields.get("trace") is Some(Array(trace)) else {
    abort("Unexpected \{verdict} decision in diff trace")
  }
  match rule {
    None => {
      guard trace.is_empty() else { abort("Unexpected default trace") }
    }
    Some((id, file, matched_target)) => {
      let rule_id = Some(Json::number(id.to_double()))
      guard reason.get("rule_id") == rule_id &&
        reason.get("source") is Some(Object(source)) &&
        source.get("file") == Some(Json::string(file)) &&
        trace is [Object(step)] &&
        step.get("rule_id") == rule_id &&
        step.get("source") == reason.get("source") &&
        step.get("matched_target") == Some(Json::string(matched_target)) &&
        step.get("superseded") == Some(Json::boolean(false)) else {
        abort("Unexpected diff trace for \{matched_target} in \{file}")
      }
    }
  }
}

///|
fn run_diff_fixture(
  temp : String,
  name : String,
  leaf_directories : Int32,
  files_per_leaf : Int32,
  runner : String,
  before : String,
  after : String,
  scoped~ : Bool,
) -> Json {
  let directory = "\{temp}/\{name}"
  let old_rules = "\{temp}/\{name}-before.ignore"
  let new_rules = "\{temp}/\{name}-after.ignore"
  let shared_rules = "*.drop\n*.tmp\n"
  let prefix = if scoped { "app/" } else { "" }
  let inline_rules = if scoped { "" } else { shared_rules }
  write_file(old_rules, inline_rules + "retired/\n")
  write_file(new_rules, inline_rules + "publish/\n")
  make_directory(directory)
  write_file("\{directory}/anchor.txt", "example\n")
  if scoped {
    write_file("\{directory}/.gitignore", shared_rules)
    make_directory("\{directory}/app/publish")
    make_directory("\{directory}/app/retired")
    // The snapshots replace this on-disk file. Descendant rules stay in play.
    write_file("\{directory}/app/.gitignore", "*\n")
    write_file("\{directory}/app/publish/.gitignore", "!file-0.txt\n")
    write_file("\{directory}/app/retired/.gitignore", "!file-0.txt\n")
  }
  let suffixes = ["txt", "drop", "keep", "tmp"]
  for leaf in 0..<leaf_directories {
    let parent = if leaf % 2 == 0 { "retired" } else { "publish" }
    let folder = "\{directory}/\{prefix}\{parent}/unit-\{leaf}/data"
    make_directory(folder)
    for index in 0..<files_per_leaf {
      write_file("\{folder}/file-\{index}.\{suffixes[index % 4]}", "example\n")
    }
  }
  let command = [
    "diff", "--before", old_rules, "--after", new_rules, "--dir", directory, "--json",
  ]
  if scoped {
    command.push("--scope")
    command.push("app")
  }
  let args = FixedArray::from_array(command.exact_view())
  let output = "\{temp}/diff.json"
  let metrics = "\{temp}/metrics.json"
  let warm_before = measure_command(runner, before, output, metrics, args)
  let warm_after = measure_command(runner, after, output, metrics, args)
  guard warm_before.sha256 == warm_after.sha256 else {
    abort("Warmup diff JSON differs for \{name}")
  }
  let data_files = leaf_directories * files_per_leaf
  let unchanged_ignored = data_files / 2
  let unchanged_included = if scoped { 4 } else { 1 }
  // Each half contributes two directories per leaf and one parent directory.
  // Scoped mode also includes each parent's retained .gitignore file.
  let changed = leaf_directories / 2 * (files_per_leaf / 2 + 2) +
    (if scoped { 2 } else { 1 })
  let total_entries = unchanged_ignored + unchanged_included + 2 * changed
  let json = @json.parse(read_file(output)[:]) catch {
    err => abort("Cannot parse diff JSON: \{err.to_string()}")
  }
  guard json is Object(report) &&
    report.get("total_entries") == Some(Json::number(total_entries.to_double())) &&
    report.get("unchanged_included") ==
    Some(Json::number(unchanged_included.to_double())) &&
    report.get("unchanged_ignored") ==
    Some(Json::number(unchanged_ignored.to_double())) &&
    report.get("invalid_paths") is Some(Array([])) &&
    report.get("newly_ignored") is Some(Array(ignored)) &&
    report.get("newly_included") is Some(Array(included)) &&
    ignored.length() == changed &&
    included.length() == changed else {
    abort("Unexpected entry counts in diff report for \{name}")
  }
  let publish = "\{prefix}publish"
  let retired = "\{prefix}retired"
  let now_ignored = "\{publish}/unit-1/data/file-0.txt"
  let now_included = "\{retired}/unit-0/data/file-0.txt"
  let ignored_sample = diff_change(ignored, now_ignored)
  let included_sample = diff_change(included, now_included)
  let before_source = if scoped { "app/.gitignore" } else { old_rules }
  let after_source = if scoped { "app/.gitignore" } else { new_rules }
  validate_diff_trace(
    ignored_sample.get("after"),
    "ignored",
    "blocked_by_ignored_parent",
    rule=Some((3, after_source, publish)),
  )
  validate_diff_trace(
    included_sample.get("before"),
    "ignored",
    "blocked_by_ignored_parent",
    rule=Some((3, before_source, retired)),
  )
  if scoped {
    validate_diff_trace(
      ignored_sample.get("before"),
      "included",
      "matched_rule",
      rule=Some((4, "\{publish}/.gitignore", now_ignored)),
    )
    validate_diff_trace(
      included_sample.get("after"),
      "included",
      "matched_rule",
      rule=Some((5, "\{retired}/.gitignore", now_included)),
    )
  } else {
    validate_diff_trace(
      ignored_sample.get("before"),
      "included",
      "default_included",
    )
    validate_diff_trace(
      included_sample.get("after"),
      "included",
      "default_included",
    )
  }
  let (before_summary, after_summary) = compare_command_trials(
    runner,
    before,
    after,
    output,
    metrics,
    warm_before.sha256,
    args,
  )
  {
    "fixture": Json::string(name),
    "dataFiles": Json::number(data_files.to_double()),
    "leafDirectories": Json::number(leaf_directories.to_double()),
    "totalEntries": Json::number(total_entries.to_double()),
    "newlyIgnored": Json::number(changed.to_double()),
    "newlyIncluded": Json::number(changed.to_double()),
    "unchangedIgnored": Json::number(unchanged_ignored.to_double()),
    "unchangedIncluded": Json::number(unchanged_included.to_double()),
    "tracePaths": Json::array([
      Json::string(now_ignored),
      Json::string(now_included),
    ]),
    "trialsPerBuild": Json::number(trials_per_build.to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(warm_before.sha256),
    "before": before_summary,
    "after": after_summary,
  }
}
