///|
fn unrelated_root_rule(index : Int32) -> String {
  let directory = "components/collector-\{index % 977}/integration-fixtures/run-\{index / 977}/outputs"
  match index % 6 {
    0 => "/\{directory}/**/profile-\{index}.trace"
    1 => "\{directory}/temp/record-\{index}-?.bin"
    2 => "!/\{directory}/retained/report-\{index}-[0-9].json"
    3 => "\{directory}/归档/📦历史快照/snap-\{index}.dat"
    4 => "/\{directory}/escaped/\\#sample-\{index}.log"
    _ => "/\{directory}/cache/bundle-\{index}-[!a-z].tmp"
  }
}

///|
fn write_large_root_rules(file : String, block_count : Int32) -> (Int32, Int32) {
  write_file(
    file, "\u{FEFF}# Root outputs and project cache\r\n*.log\r\n[unclosed\r\ncache/\r\n!cache/layer/keep.log\r\n\r\n",
  )
  let block_lines = 4096
  for block in 0..<block_count {
    let text = StringBuilder()
    text.write_string("# Generated rules for temporary integration outputs\r\n")
    for line in 0..<block_lines {
      text.write_string(unrelated_root_rule(block * block_lines + line))
      text.write_string("\r\n")
    }
    text.write_string("\r\n[unclosed\r\n")
    append_file(file, text.to_string())
  }
  // Keep the last rule unterminated so both parsers must flush the last line.
  append_file(file, "cache/\r\n!cache/layer/keep.log\r\n!docs/keep.log")
  (block_count * block_lines, 7 + block_count * (block_lines + 3))
}

///|
fn validate_large_root_explain(
  output : String,
  target : String,
  mode_flat : Bool,
  unrelated : Int32,
  tail_line : Int32,
) -> (Array[Json], Array[Json], Array[Json]) {
  let report = @json.parse(read_file(output)[:]) catch {
    err => abort("Cannot parse large-root explain JSON: \{err.to_string()}")
  }
  let expected_id = if mode_flat { unrelated + 5 } else { unrelated + 4 }
  let expected_line = if mode_flat { tail_line + 1 } else { tail_line }
  let expected_verdict = if mode_flat { "included" } else { "ignored" }
  let expected_reason = if mode_flat {
    "matched_rule"
  } else {
    "blocked_by_ignored_parent"
  }
  guard report is Object(fields) &&
    fields.get("decision") is Some(Object(decision)) &&
    decision.get("path") == Some(Json::string(target)) &&
    decision.get("verdict") == Some(Json::string(expected_verdict)) &&
    decision.get("reason") is Some(Object(reason)) &&
    reason.get("kind") == Some(Json::string(expected_reason)) &&
    reason.get("rule_id") == Some(Json::number(expected_id.to_double())) &&
    reason.get("source") is Some(Object(source)) &&
    source.get("file") == Some(Json::string(".gitignore")) &&
    source.get("line") == Some(Json::number(expected_line.to_double())) &&
    decision.get("trace") is Some(Array(trace)) &&
    fields.get("blocked_negations") is Some(Array(blocked)) else {
    abort("Unexpected effective large-root rule for \{target}")
  }
  if !mode_flat {
    guard reason.get("parent") == Some(Json::string("cache")) else {
      abort("Expected cache to be the first ignored ancestor")
    }
  }
  let expected_rules = if mode_flat {
    [1, 2, 3, unrelated + 4, unrelated + 5]
  } else {
    [2, unrelated + 4]
  }
  let expected_lines = if mode_flat {
    [2, 4, 5, tail_line, tail_line + 1]
  } else {
    [4, tail_line]
  }
  let expected_targets = if mode_flat {
    [target, "cache", target, "cache", target]
  } else {
    ["cache", "cache"]
  }
  guard trace.length() == expected_rules.length() else {
    abort("Unexpected number of large-root explanation steps")
  }
  for i, step in trace.iter2() {
    guard step is Object(record) &&
      record.get("rule_id") == Some(Json::number(expected_rules[i].to_double())) &&
      record.get("matched_target") == Some(Json::string(expected_targets[i])) &&
      record.get("superseded") == Some(Json::boolean(i + 1 < trace.length())) &&
      record.get("source") is Some(Object(origin)) &&
      origin.get("file") == Some(Json::string(".gitignore")) &&
      origin.get("line") == Some(Json::number(expected_lines[i].to_double())) else {
      abort("Unexpected large-root trace step \{i}")
    }
  }
  let blocked_ids : Array[Int32] = if mode_flat {
    []
  } else {
    [3, unrelated + 5]
  }
  let blocked_lines = [5, tail_line + 1]
  guard blocked.length() == blocked_ids.length() else {
    abort("Unexpected number of blocked negations")
  }
  for i, item in blocked.iter2() {
    guard item is Object(entry) &&
      entry.get("rule_id") == Some(Json::number(blocked_ids[i].to_double())) &&
      entry.get("source") is Some(Object(origin)) &&
      origin.get("file") == Some(Json::string(".gitignore")) &&
      origin.get("line") == Some(Json::number(blocked_lines[i].to_double())) else {
      abort("Unexpected blocked large-root negation \{i}")
    }
  }
  (
    expected_rules.map(id => Json::number(id.to_double())),
    expected_lines.map(line => Json::number(line.to_double())),
    blocked_ids.map(id => Json::number(id.to_double())),
  )
}

///|
fn run_large_root_explain(
  temp : String,
  runner : String,
  before : String,
  after : String,
) -> Unit {
  let directory = "\{temp}/large-root"
  let root_rule_file = "\{directory}/.gitignore"
  make_directory("\{directory}/cache/layer")
  make_directory("\{directory}/docs")
  let target = "cache/layer/keep.log"
  let extra_targets = ["cache/layer/drop.log", "docs/keep.log", "notes.txt"]
  let data_targets = [target, ..extra_targets]
  for file in data_targets {
    write_file("\{directory}/\{file}", "example\n")
  }
  let (unrelated, tail_line) = write_large_root_rules(root_rule_file, 32)
  verify_explanations(before, after, directory, extra_targets)
  let output = "\{temp}/large-root-explain.json"
  let metrics = "\{temp}/large-root-metrics.json"
  for mode_flat in [false, true] {
    let name = if mode_flat {
      "explain-large-root-flat"
    } else {
      "explain-large-root-git"
    }
    let command : FixedArray[String] = if mode_flat {
      ["explain", directory, target, "--json", "--flat"]
    } else {
      ["explain", directory, target, "--json"]
    }
    let old_warm = measure_command(runner, before, output, metrics, command)
    let new_warm = measure_command(runner, after, output, metrics, command)
    guard old_warm.sha256 == new_warm.sha256 else {
      abort("Warmup explain JSON differs for \{name}")
    }
    let (ids, lines, blocked) = validate_large_root_explain(
      output, target, mode_flat, unrelated, tail_line,
    )
    let (old_summary, new_summary) = compare_command_trials(
      runner,
      before,
      after,
      output,
      metrics,
      old_warm.sha256,
      command,
    )
    let summary : Json = {
      "fixture": Json::string(name),
      "target": Json::string(target),
      "dataFiles": Json::number(data_targets.length().to_double()),
      "rootRuleFileBytes": Json::number(file_size(root_rule_file).to_double()),
      "rootValidRules": Json::number((unrelated + 6).to_double()),
      "traceRuleIds": Json::array(ids),
      "traceSourceLines": Json::array(lines),
      "blockedNegationIds": Json::array(blocked),
      "trialsPerBuild": Json::number(trials_per_build.to_double()),
      "resultBytes": Json::number(file_size(output).to_double()),
      "resultSha256": Json::string(old_warm.sha256),
      "before": old_summary,
      "after": new_summary,
    }
    println(summary.stringify())
  }
}
