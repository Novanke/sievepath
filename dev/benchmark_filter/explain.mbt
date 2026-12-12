///|
fn explain_rule_ids(report_file : String) -> Array[Json] {
  let text = read_file(report_file)
  let json = @json.parse(text[:]) catch {
    err => abort("Cannot parse explain JSON: \{err.to_string()}")
  }
  guard json is Object(report) &&
    report.get("decision") is Some(Object(decision)) &&
    decision.get("reason") is Some(Object(reason)) &&
    reason.get("rule_id") is Some(Number(27.0, ..)) &&
    reason.get("source") is Some(Object(source)) &&
    source.get("file") is Some(String("workspace/group-1/.gitignore")) &&
    decision.get("trace") is Some(Array([Object(first), Object(last)])) &&
    first.get("rule_id") is Some(Number(26.0, ..)) &&
    last.get("rule_id") is Some(Number(27.0, ..)) else {
    abort("Explain did not preserve the applicable rules' global IDs")
  }
  [Json::number(26.0), Json::number(27.0)]
}

///|
fn run_explain_fixture(
  temp : String,
  name : String,
  leaf_directories : Int32,
  files_per_leaf : Int32,
  runner : String,
  before : String,
  after : String,
) -> Json {
  let directory = "\{temp}/\{name}"
  let targets = create_fixture(
    directory,
    leaf_directories,
    files_per_leaf,
    explain=true,
  )
  let target = "workspace/group-1/active/unit-1/data/file-0.txt"
  let output = "\{temp}/explain.json"
  let metrics = "\{temp}/metrics.json"
  verify_explanations(before, after, directory, targets)
  let before_warm = measure(runner, before, directory, output, metrics, target~)
  let after_warm = measure(runner, after, directory, output, metrics, target~)
  guard before_warm.sha256 == after_warm.sha256 else {
    abort("Warmup explain JSON differs for \{target}")
  }
  let rule_ids = explain_rule_ids(output)
  let (before_summary, after_summary) = compare_trials(
    runner,
    before,
    after,
    directory,
    output,
    metrics,
    before_warm.sha256,
    target~,
  )
  {
    "fixture": Json::string(name),
    "dataFiles": Json::number((leaf_directories * files_per_leaf).to_double()),
    "leafDirectories": Json::number(leaf_directories.to_double()),
    "target": Json::string(target),
    "traceRuleIds": Json::array(rule_ids),
    "trialsPerBuild": Json::number(trials_per_build.to_double()),
    "explainCases": Json::number(targets.length().to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(before_warm.sha256),
    "before": before_summary,
    "after": after_summary,
  }
}
