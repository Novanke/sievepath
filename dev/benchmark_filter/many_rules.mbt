///|
fn sibling_rule(index : Int32, large_rule_text : Bool) -> String {
  if large_rule_text {
    let scope = "packages/component-\{index % 52}/integration-fixtures/records/v\{index / 52}"
    match index % 4 {
      0 => "\{scope}/build-output/**/manifest-[0-9]/artifact-\{index}[0-9]?.js"
      1 =>
        "!\{scope}/baseline-results/snapshots/run-\{index}/accepted-review.log"
      2 => "/\{scope}/test-output/profiling/\\#captured-event-\{index}.trace"
      _ =>
        "/\{scope}/归档资料/历史快照/历史报告-\{index}/[0-9]桶*.txt"
    }
  } else {
    match index % 4 {
      0 => "build/**/artifact-\{index}[0-9]?.js"
      1 => "!log/archive-\{index}.log"
      2 => "\\#literal-\{index}"
      _ => "模块/\{index}/[0-9]桶*.txt"
    }
  }
}

///|
fn write_sibling_rules(
  root : String,
  siblings : (Int32, Int32),
  rules_per_file : Int32,
  large_rule_text~ : Bool,
) -> Int32 {
  let (before_count, after_count) = siblings
  let content = StringBuilder()
  let newline = if large_rule_text { "\r\n" } else { "\n" }
  // None of these leading lines consumes an ID.
  content.write_string(
    "\u{FEFF}# Sibling file\{newline}\{newline}[unclosed\{newline}",
  )
  for index in 0..<(rules_per_file - 1) {
    content.write_string(sibling_rule(index, large_rule_text))
    content.write_string(newline)
  }
  let rules = content.to_string()
  let mut rule_text_bytes = 0
  // The same-depth files in these branches sort before and after
  // selected/docs/.gitignore in deterministic discovery order.
  for (branch, count) in [("a-before", before_count), ("z-after", after_count)] {
    for index in 0..<count {
      let directory = "\{root}/\{branch}/slot-\{index}"
      make_directory(directory)
      let file = "\{directory}/.gitignore"
      write_file(file, rules + "!meta/\{branch}-\{index}.json\{newline}")
      if large_rule_text {
        rule_text_bytes += file_size(file)
      }
      write_file("\{directory}/note.txt", "example\n")
    }
  }
  rule_text_bytes
}

///|
fn run_many_rules_fixture(
  temp : String,
  name : String,
  siblings : (Int32, Int32),
  rules_per_file : Int32,
  runner : String,
  before : String,
  after : String,
  large_rule_text~ : Bool = false,
) -> Json {
  let directory = "\{temp}/\{name}"
  make_directory("\{directory}/selected/docs")
  make_directory("\{directory}/selected/cache")
  write_file("\{directory}/.gitignore", "*.log\ncache/\n!manual.txt\n")
  write_file("\{directory}/selected/.gitignore", "*.log\n!cache/keep.log\n")
  write_file("\{directory}/selected/docs/.gitignore", "keep.log\n!keep.log\n")
  let target = "selected/docs/keep.log"
  let targets = [target, "selected/docs/drop.log", "selected/cache/keep.log"]
  for path in targets {
    write_file("\{directory}/\{path}", "example\n")
  }
  let rule_text_bytes = write_sibling_rules(
    directory,
    siblings,
    rules_per_file,
    large_rule_text~,
  )
  let (before_count, after_count) = siblings
  let sibling_count = before_count + after_count
  let preceding = before_count * rules_per_file
  let fixture : ExplainFixture = {
    name,
    directory,
    target,
    extra_targets: targets,
    source_file: "selected/docs/.gitignore",
    rule_ids: [1, 4, preceding + 6, preceding + 7],
    leaf_directories: sibling_count + 2,
    data_files: sibling_count + targets.length(),
  }
  let report = measure_explain_fixture(temp, fixture, runner, before, after)
  report["ruleFiles"] = Json::number((sibling_count + 3).to_double())
  report["offScopeValidRules"] = Json::number(
    (sibling_count * rules_per_file).to_double(),
  )
  report["precedingOffScopeValidRules"] = Json::number(preceding.to_double())
  if large_rule_text {
    let total = rule_text_bytes +
      file_size("\{directory}/.gitignore") +
      file_size("\{directory}/selected/.gitignore") +
      file_size("\{directory}/selected/docs/.gitignore")
    report["ruleTextBytes"] = Json::number(total.to_double())
  }
  Json::object(report)
}
