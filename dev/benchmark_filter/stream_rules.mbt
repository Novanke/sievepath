///|
fn recorded_rule_line(index : Int32) -> String {
  let scope = "packages/component-\{index % 97}/test-support/integration-fixtures/recordings/build-\{index / 97}/platform-\{index % 11}/captured-output"
  match index % 8 {
    0 => "# Recorded integration output for \{scope}"
    1 => ""
    2 => "\{scope}/logs/**/shard-\{index}-[0-9][0-9]?.log"
    3 => "!\{scope}/expected-results/manual-review-\{index}.log"
    4 => "/\{scope}/profiling/\\#captured-event-\{index}.trace"
    5 => "/\{scope}/归档/📦历史快照/report-\{index}-[0-9桶]?.json"
    6 => "\{scope}/snapshots/**/capture-\{index}-[!a-z]?.bin"
    _ => "\{scope}/export/pending-artifacts-\{index}/"
  }
}

///|
fn write_large_rule_file(file : String, block_count : Int32) -> Int32 {
  write_file(
    file, "\u{FEFF}# Generated integration-artifact rules\r\n[unclosed\r\n",
  )
  let block_lines = 4096
  for block in 0..<block_count {
    let text = StringBuilder()
    for index in 0..<block_lines {
      text.write_string(recorded_rule_line(block * block_lines + index))
      text.write_string("\r\n")
    }
    append_file(file, text.to_string())
  }
  // This last valid rule has no terminating LF.
  append_file(file, "!packages/release-validation/expected-results/last.json")
  block_count * block_lines / 8 * 6 + 1
}

///|
fn run_stream_rules_fixture(
  temp : String,
  runner : String,
  before : String,
  after : String,
  before_target : Bool,
) -> Json {
  let name = if before_target {
    "stream-rules-before"
  } else {
    "stream-rules-after"
  }
  let directory = "\{temp}/\{name}"
  let branch = if before_target { "a-archive" } else { "z-archive" }
  let large_relative = "\{branch}/retired-recordings/.gitignore"
  let large_file = "\{directory}/\{large_relative}"
  make_directory("\{directory}/\{branch}/retired-recordings")
  make_directory("\{directory}/selected/docs")
  make_directory("\{directory}/selected/cache")
  write_file(
    "\{directory}/.gitignore",
    "\u{FEFF}# Top-level output rules\r\n*.log\r\ncache/\r\n!manual.txt\r\n",
  )
  write_file(
    "\{directory}/selected/.gitignore",
    "# Project overrides\r\n*.log\r\n!cache/keep.log\r\n",
  )
  write_file(
    "\{directory}/selected/docs/.gitignore",
    "\u{FEFF}# Documentation snapshots\r\n\r\nkeep.log\r\n[unclosed\r\n!keep.log",
  )
  let valid = write_large_rule_file(large_file, 40)
  let preceding = if before_target { valid } else { 0 }
  let trace_lines = [2, 2, 3, 5]
  let target = "selected/docs/keep.log"
  let targets = [target, "selected/docs/drop.log", "selected/cache/keep.log"]
  for path in targets {
    write_file("\{directory}/\{path}", "example\n")
  }
  let fixture : ExplainFixture = {
    name,
    directory,
    target,
    extra_targets: targets,
    source_file: "selected/docs/.gitignore",
    rule_ids: [1, 4, preceding + 6, preceding + 7],
    leaf_directories: 3,
    data_files: targets.length(),
  }
  let report = measure_explain_fixture(
    temp,
    fixture,
    runner,
    before,
    after,
    trace_lines~,
  )
  report["ruleFiles"] = Json::number(4.0)
  report["largeRuleFile"] = Json::string(large_relative)
  report["largeRuleFileBytes"] = Json::number(file_size(large_file).to_double())
  report["offScopeValidRules"] = Json::number(valid.to_double())
  report["precedingOffScopeValidRules"] = Json::number(preceding.to_double())
  report["traceSourceLines"] = Json::array(
    trace_lines.map(line => Json::number(line.to_double())),
  )
  Json::object(report)
}
