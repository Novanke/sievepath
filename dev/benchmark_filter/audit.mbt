///|
fn write_audit_rules(
  file : String,
  count : Int32,
  prefix~ : String = "",
) -> Unit {
  let rules = StringBuilder()
  rules.write_string(prefix)
  for index in 0..<count {
    if index % 8 == 0 {
      rules.write_string("reports/unit-\{index}-*.log\n")
    } else {
      rules.write_string("generated/unit-\{index}.cache\n")
    }
  }
  write_file(file, rules.to_string())
}

///|
fn audit_source(scope : String, line : Int32, raw : String) -> Json {
  let file = if scope == "" { ".gitignore" } else { "\{scope}/.gitignore" }
  {
    "file": Json::string(file),
    "scope_dir": Json::string(scope),
    "line": Json::number(line.to_double()),
    "raw_line": Json::string(raw),
  }
}

///|
fn validate_audit_report(output : String, rule_count : Int32) -> Int32 {
  let json = @json.parse(read_file(output)[:]) catch {
    err => abort("Cannot parse audit JSON: \{err.to_string()}")
  }
  let root_duplicate = "cache/repeated.log"
  let root_override = "artifacts/old.cache"
  let nested = "packages/audit-fixture"
  let nested_duplicate = "reports/preview.log"
  let nested_first = audit_source(nested, 2, nested_duplicate)
  let nested_second = audit_source(nested, 3, nested_duplicate)
  let wildcard = audit_source(nested, 4, "*")
  let expected = [
    (
      "duplicate_rule",
      audit_source("", 3, root_duplicate),
      audit_source("", 2, root_duplicate),
    ),
    (
      "shadowed_rule",
      audit_source("", 4, root_override),
      audit_source("", 5, "!\{root_override}"),
    ),
    ("shadowed_rule", nested_first, wildcard),
    ("duplicate_rule", nested_second, nested_first),
    ("shadowed_rule", nested_second, wildcard),
    ("broad_wildcard", wildcard, Json::null()),
  ]
  guard json is Object(report) &&
    report.get("rule_count") == Some(Json::number(rule_count.to_double())) &&
    report.get("error_count") == Some(Json::number(0.0)) &&
    report.get("info_count") == Some(Json::number(0.0)) &&
    report.get("warning_count") ==
    Some(Json::number(expected.length().to_double())) &&
    report.get("findings") is Some(Array(findings)) &&
    findings.length() == expected.length() else {
    abort("Unexpected audit counts")
  }
  for index, entry in expected {
    let (kind, source, related) = entry
    guard findings[index] is Object(finding) &&
      finding.get("severity") == Some(Json::string("warning")) &&
      finding.get("kind") == Some(Json::string(kind)) &&
      finding.get("source") == Some(source) &&
      finding.get("related_source") == Some(related) else {
      abort("Unexpected ordered audit finding at index \{index}")
    }
  }
  expected.length()
}

///|
fn run_audit_fixture(
  temp : String,
  runner : String,
  before : String,
  after : String,
) -> Json {
  let name = "audit-large-scoped-rules"
  let directory = "\{temp}/\{name}"
  let root_rules = 4000
  let package_count = 80
  let rules_per_package = 200
  let rule_count = root_rules + package_count * rules_per_package + 7
  make_directory(directory)
  write_audit_rules(
    "\{directory}/.gitignore",
    root_rules,
    prefix="# Shared excludes\ncache/repeated.log\ncache/repeated.log\nartifacts/old.cache\n!artifacts/old.cache\n",
  )
  for index in 0..<package_count {
    let scope = "\{directory}/packages/package-\{index}"
    make_directory(scope)
    write_audit_rules("\{scope}/.gitignore", rules_per_package)
  }
  let checked_scope = "\{directory}/packages/audit-fixture"
  make_directory(checked_scope)
  write_file(
    "\{checked_scope}/.gitignore",
    "# Check warning order and sources\nreports/preview.log\nreports/preview.log\n*\n",
  )
  let output = "\{temp}/audit.json"
  let metrics = "\{temp}/metrics.json"
  let command : FixedArray[String] = ["audit", directory, "--json"]
  let strict_command : FixedArray[String] = [
    "audit", directory, "--json", "--strict",
  ]
  let warm_before = measure_command(runner, before, output, metrics, command)
  let warnings = validate_audit_report(output, rule_count)
  let warm_after = measure_command(runner, after, output, metrics, command)
  let expected_hash = warm_before.sha256
  guard warm_after.sha256 == expected_hash else {
    abort("Warmup audit JSON differs")
  }
  for bundle in [before, after] {
    let strict = measure_command(
      runner,
      bundle,
      output,
      metrics,
      strict_command,
      exit_code=2,
    )
    guard strict.sha256 == expected_hash else {
      abort("Strict audit JSON differs for \{bundle}")
    }
  }
  let (before_summary, after_summary) = compare_command_trials(
    runner, before, after, output, metrics, expected_hash, command,
  )
  {
    "fixture": Json::string(name),
    "ruleFiles": Json::number((package_count + 2).to_double()),
    "effectiveRules": Json::number(rule_count.to_double()),
    "warningCount": Json::number(warnings.to_double()),
    "strictExitStatus": Json::number(2.0),
    "trialsPerBuild": Json::number(trials_per_build.to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(expected_hash),
    "before": before_summary,
    "after": after_summary,
  }
}

///|
fn run_negation_fixture(
  temp : String,
  runner : String,
  before : String,
  after : String,
  scoped : Bool,
) -> Json {
  let name = if scoped { "many-scopes" } else { "shared-root" }
  let directory = "\{temp}/\{name}"
  let groups = if scoped { 100 } else { 1 }
  let files_per_group = 4000 / groups
  make_directory(directory)
  let rules = StringBuilder()
  rules.write_string("assets/private/\n")
  for n in 0..<files_per_group {
    rules.write_string("!assets/public/keep-\{n}.png\n")
  }
  rules.write_string("!assets/private/item.txt\n")
  let content = rules.to_string()
  for group in 0..<groups {
    let folder = if scoped { "\{directory}/pkg-\{group}" } else { directory }
    make_directory(folder)
    write_file("\{folder}/.gitignore", content)
  }
  let output = "\{temp}/report.json"
  let metrics = "\{temp}/metrics.json"
  let command : FixedArray[String] = ["audit", directory, "--json", "--strict"]
  let old = measure_command(
    runner,
    before,
    output,
    metrics,
    command,
    exit_code=2,
  )
  let current = measure_command(
    runner,
    after,
    output,
    metrics,
    command,
    exit_code=2,
  )
  let json = @json.parse(read_file(output)[:]) catch {
    err => abort(err.to_string())
  }
  guard old.sha256 == current.sha256 &&
    json is Object(report) &&
    report.get("error_count") == Some(Json::number(groups.to_double())) &&
    report.get("findings") is Some(Array(findings)) &&
    findings.length() == groups else {
    abort("Unexpected negation audit report")
  }
  for finding in findings {
    guard finding is Object(row) &&
      row.get("kind") == Some(Json::string("unreachable_negation")) &&
      row.get("source") is Some(Object(source)) &&
      source.get("scope_dir") is Some(String(scope)) &&
      row.get("related_source") ==
      Some(audit_source(scope, 1, "assets/private/")) else {
      abort("Incorrect negation blocker")
    }
  }
  let (old_stats, new_stats) = compare_command_trials(
    runner,
    before,
    after,
    output,
    metrics,
    old.sha256,
    command,
    exit_code=2,
  )
  {
    "fixture": Json::string(name),
    "ruleFiles": Json::number(groups.to_double()),
    "rules": Json::number((groups * (files_per_group + 2)).to_double()),
    "sha256": Json::string(old.sha256),
    "before": old_stats,
    "after": new_stats,
  }
}

///|
/// 每个目录都有重复规则和最后一条全通配规则。仅产生警告，
/// 便于在同一份报告上验证普通模式和严格模式的退出码。
fn run_audit_output_fixture(
  temp : String,
  runner : String,
  before : String,
  after : String,
) -> Unit {
  let directory = "\{temp}/audit-output"
  let groups = 128
  let repeated = 256
  let rules = StringBuilder()
  for _ in 0..<repeated {
    rules.write_string("reports/示例-📁-\"preview\".log\n")
  }
  rules.write_string("*\n")
  let content = rules.to_string()
  for index in 0..<groups {
    let folder = "\{directory}/packages/module-\{index}"
    make_directory(folder)
    write_file("\{folder}/.gitignore", content)
  }
  let output = "\{temp}/audit-output.txt"
  let metrics = "\{temp}/metrics.json"
  for as_json in [false, true] {
    let command : FixedArray[String] = if as_json {
      ["audit", directory, "--json"]
    } else {
      ["audit", directory]
    }
    let strict : FixedArray[String] = if as_json {
      ["audit", directory, "--json", "--strict"]
    } else {
      ["audit", directory, "--strict"]
    }
    let baseline = measure_command(runner, before, output, metrics, command)
    let current = measure_command(runner, after, output, metrics, command)
    guard current.sha256 == baseline.sha256 else {
      abort("Audit output changed")
    }
    for bundle in [before, after] {
      let sample = measure_command(
        runner,
        bundle,
        output,
        metrics,
        strict,
        exit_code=2,
      )
      guard sample.sha256 == baseline.sha256 else {
        abort("Strict output changed")
      }
    }
    let (old_stats, new_stats) = compare_command_trials(
      runner,
      before,
      after,
      output,
      metrics,
      baseline.sha256,
      command,
    )
    let result : Json = {
      "format": Json::string(if as_json { "json" } else { "text" }),
      "ruleFiles": Json::number(groups.to_double()),
      "rules": Json::number((groups * (repeated + 1)).to_double()),
      "expectedWarnings": Json::number((groups * repeated * 2).to_double()),
      "bytes": Json::number(file_size(output).to_double()),
      "sha256": Json::string(baseline.sha256),
      "before": old_stats,
      "after": new_stats,
    }
    println(result.stringify())
  }
}

///|
fn run_directory_audit_fixture(
  temp : String,
  runner : String,
  before : String,
  after : String,
) -> Unit {
  let dir = "\{temp}/workspace"
  let rules = StringBuilder()
  rules.write_string("packages/**/cache/\n")
  let projects = 2048
  for n in 0..<projects {
    let folder = if n % 16 == 0 { "cache" } else { "public" }
    let path = "packages/project-\{n}/\{folder}"
    make_directory("\{dir}/\{path}")
    write_file("\{dir}/\{path}/keep.js", "export {}\n")
    rules.write_string("!\{path}/keep.js\n")
  }
  write_file("\{dir}/.gitignore", rules.to_string())
  let output = "\{temp}/audit.json"
  let metrics = "\{temp}/metrics.json"
  let command : FixedArray[String] = ["audit", dir, "--strict", "--json"]
  let old = measure_command(
    runner,
    before,
    output,
    metrics,
    command,
    exit_code=2,
  )
  let current = measure_command(
    runner,
    after,
    output,
    metrics,
    command,
    exit_code=2,
  )
  let json = @json.parse(read_file(output)[:]) catch {
    err => abort(err.to_string())
  }
  guard old.sha256 == current.sha256 &&
    json is Object(report) &&
    report.get("findings") is Some(Array(findings)) &&
    findings.length() == projects / 16 else {
    abort("Unexpected directory audit report")
  }
  for i, finding in findings {
    let n = i * 16
    guard finding is Object(row) &&
      row.get("kind") == Some(Json::string("unreachable_negation")) &&
      row.get("source") ==
      Some(audit_source("", n + 2, "!packages/project-\{n}/cache/keep.js")) &&
      row.get("related_source") ==
      Some(audit_source("", 1, "packages/**/cache/")) else {
      abort("Wrong negation or blocker at index \{i}")
    }
  }
  let (old_stats, new_stats) = compare_command_trials(
    runner,
    before,
    after,
    output,
    metrics,
    old.sha256,
    command,
    exit_code=2,
  )
  let result : Json = {
    "projects": Json::number(projects.to_double()),
    "errors": Json::number(findings.length().to_double()),
    "sha256": Json::string(old.sha256),
    "before": old_stats,
    "after": new_stats,
  }
  println(result.stringify())
}
