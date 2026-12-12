///|
struct ExplainFixture {
  name : String
  directory : String
  target : String
  extra_targets : Array[String]
  source_file : String
  rule_ids : Array[Int32]
  leaf_directories : Int32
  data_files : Int32
}

///|
fn validate_explain(
  report_file : String,
  fixture : ExplainFixture,
  trace_lines : Array[Int32],
) -> Array[Json] {
  let text = read_file(report_file)
  let json = @json.parse(text[:]) catch {
    err => abort("Cannot parse explain JSON: \{err.to_string()}")
  }
  let expected = fixture.rule_ids.map(id => Json::number(id.to_double()))
  guard json is Object(report) &&
    report.get("decision") is Some(Object(decision)) &&
    decision.get("verdict") is Some(String("included")) &&
    decision.get("reason") is Some(Object(reason)) &&
    reason.get("rule_id") == expected.last() &&
    reason.get("source") is Some(Object(source)) &&
    source.get("file") == Some(Json::string(fixture.source_file)) &&
    decision.get("trace") is Some(Array(trace)) else {
    abort("Explain did not preserve the applicable rules' global IDs")
  }
  let actual = trace.map(step => {
    guard step is Object(fields) && fields.get("rule_id") is Some(id) else {
      abort("Expected rule_id in explain trace")
    }
    id
  })
  guard actual == expected else {
    abort("Unexpected trace rule IDs: \{Json::array(actual).stringify()}")
  }
  if !trace_lines.is_empty() {
    let expected_lines = trace_lines.map(line => Json::number(line.to_double()))
    let actual_lines = trace.map(step => {
      guard step is Object(fields) &&
        fields.get("source") is Some(Object(source)) &&
        source.get("line") is Some(line) else {
        abort("Expected source line in explain trace")
      }
      line
    })
    guard actual_lines == expected_lines &&
      source.get("line") == expected_lines.last() else {
      abort(
        "Unexpected trace source lines: \{Json::array(actual_lines).stringify()}",
      )
    }
  }
  actual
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
  let fixture : ExplainFixture = {
    name,
    directory,
    target: "workspace/group-1/active/unit-1/data/file-0.txt",
    extra_targets: targets,
    source_file: "workspace/group-1/.gitignore",
    rule_ids: [26, 27],
    leaf_directories,
    data_files: leaf_directories * files_per_leaf,
  }
  Json::object(measure_explain_fixture(temp, fixture, runner, before, after))
}

///|
fn measure_explain_fixture(
  temp : String,
  fixture : ExplainFixture,
  runner : String,
  before : String,
  after : String,
  trace_lines~ : Array[Int32] = [],
) -> Map[String, Json] {
  let {
    name,
    directory,
    target,
    extra_targets,
    leaf_directories,
    data_files,
    ..
  } = fixture
  let output = "\{temp}/explain.json"
  let metrics = "\{temp}/metrics.json"
  verify_explanations(before, after, directory, extra_targets)
  let before_warm = measure(runner, before, directory, output, metrics, target~)
  let after_warm = measure(runner, after, directory, output, metrics, target~)
  guard before_warm.sha256 == after_warm.sha256 else {
    abort("Warmup explain JSON differs for \{target}")
  }
  let rule_ids = validate_explain(output, fixture, trace_lines)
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
    "dataFiles": Json::number(data_files.to_double()),
    "leafDirectories": Json::number(leaf_directories.to_double()),
    "target": Json::string(target),
    "traceRuleIds": Json::array(rule_ids),
    "trialsPerBuild": Json::number(trials_per_build.to_double()),
    "explainCases": Json::number(extra_targets.length().to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(before_warm.sha256),
    "before": before_summary,
    "after": after_summary,
  }
}
