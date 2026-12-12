///|
fn write_sibling_rules(
  root : String,
  sibling_directories : Int32,
  rules_per_file : Int32,
) -> Unit {
  let content = StringBuilder()
  // None of these leading lines consumes an ID.
  content.write_string("\u{FEFF}# Sibling file\n\n[unclosed\n")
  for index in 0..<(rules_per_file - 1) {
    let rule = match index % 4 {
      0 => "build/**/artifact-\{index}[0-9]?.js"
      1 => "!log/archive-\{index}.log"
      2 => "\\#literal-\{index}"
      _ => "模块/\{index}/[0-9]桶*.txt"
    }
    content.write_string(rule)
    content.write_char('\n')
  }
  let rules = content.to_string()
  // The same-depth files in these branches sort before and after
  // selected/docs/.gitignore in deterministic discovery order.
  for branch in ["a-before", "z-after"] {
    for index in 0..<sibling_directories {
      let directory = "\{root}/\{branch}/slot-\{index}"
      make_directory(directory)
      write_file(
        "\{directory}/.gitignore",
        rules + "!meta/\{branch}-\{index}.json\n",
      )
      write_file("\{directory}/note.txt", "example\n")
    }
  }
}

///|
fn run_many_rules_fixture(
  temp : String,
  name : String,
  sibling_directories : Int32,
  rules_per_file : Int32,
  runner : String,
  before : String,
  after : String,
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
  write_sibling_rules(directory, sibling_directories, rules_per_file)
  let preceding = sibling_directories * rules_per_file
  let fixture : ExplainFixture = {
    name,
    directory,
    target,
    extra_targets: targets,
    source_file: "selected/docs/.gitignore",
    rule_ids: [1, 4, preceding + 6, preceding + 7],
    leaf_directories: sibling_directories * 2 + 2,
    data_files: sibling_directories * 2 + targets.length(),
  }
  let report = measure_explain_fixture(temp, fixture, runner, before, after)
  report["ruleFiles"] = Json::number((sibling_directories * 2 + 3).to_double())
  report["offScopeValidRules"] = Json::number((preceding * 2).to_double())
  report["precedingOffScopeValidRules"] = Json::number(preceding.to_double())
  Json::object(report)
}
