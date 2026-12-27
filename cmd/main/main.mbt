///|
type CompiledInput = (@sieve.RuleFileLocation, @sieve.RuleSet)

///|
fn scan_directory_rule_files(
  root : String,
  ignore_name : String,
  options : @sieve.EvalOptions,
) -> Result[Array[CompiledInput], String] {
  let rows : Array[FixedArray[String]] = []
  let error = host_walk_dir(root, ignore_name, "", visit_paths=false, row => {
    rows.push(row)
  })
  if error != "" {
    return Err(error)
  }
  read_scanned_rules(rows, options)
}

///|
// Traverse before reading. Read in discovery order, not scope depth order.
fn read_scanned_rules(
  rows : Array[FixedArray[String]],
  options : @sieve.EvalOptions,
) -> Result[Array[CompiledInput], String] {
  let files = []
  let read = open_rule_reader(whole_file_errors=true)
  for row in rows {
    let location = @sieve.RuleFileLocation::new(row[2], row[1])
    match
      @sieve.RuleSet::from_chunks(
        emit => read(row[3], Some(emit)),
        file=row[2],
        options~,
      ) {
      Err(error) => return Err("failed to read " + row[3] + ": " + error)
      Ok(program) => files.push((location, program))
    }
  }
  Ok(files)
}

///|
fn explain_read_message(error : @sieve.ExplainReadError[String]) -> String {
  match error {
    RuleReadFailed(_, message) => message
    InputFailed(error) => error.message()
  }
}

///|
fn explain_directory(
  dir : String,
  ignore_name : String,
  target : String,
  is_dir~ : Bool,
  options~ : @sieve.EvalOptions,
) -> Result[@sieve.ExplainDetail, String] {
  let rows : Array[FixedArray[String]] = []
  let error = host_walk_dir(dir, ignore_name, "", visit_paths=false, row => {
    rows.push(row)
  })
  if error != "" {
    return Err(error)
  }
  let locations = rows.map(row => @sieve.RuleFileLocation::new(row[2], row[1]))
  let read_chunks = open_rule_reader()
  @sieve.explain_from_chunks(
    locations,
    target,
    read=(index, emit) => {
      let file = rows[index][3]
      read_chunks(file, emit).map_err(err => {
        "failed to read " + file + ": " + err
      })
    },
    is_dir~,
    options~,
  ).map_err(explain_read_message)
}

///|
fn load_single_rule_file(
  file_path : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.RuleSet, String] {
  let read = open_rule_reader(whole_file_errors=true)
  @sieve.RuleSet::from_chunks(
    emit => read(file_path, Some(emit)),
    file=file_path,
    options~,
  ).map_err(error => "failed to read rule file '" + file_path + "': " + error)
}

///|
fn cli_eval_options(flat : Bool, case_insensitive : Bool) -> @sieve.EvalOptions {
  let options = @sieve.EvalOptions::new(
    prune_ignored_dirs=!flat,
    case_sensitive=!case_insensitive,
  )
  if host_uses_windows_paths() {
    options
  } else {
    options.with_posix_paths()
  }
}

///|
fn print_usage() -> Unit {
  let help =
    #|sievepath - ReDoS-free glob & hierarchical ignore engine CLI
    #|
    #|Usage:
    #|  sievepath verify [dir] --policy <file.json> [--strict-contents] [--explain] [--html <new.html>] [--ignore-name <name> | --rules <file>] [--flat] [--case-insensitive] [--json]
    #|  sievepath demo [--html <new.html>]
    #|  sievepath filter <dir> [--ignore-name <name>] [--rules <file>] [--flat] [--case-insensitive] [--show-ignored] [--json]
    #|  sievepath explain <dir> <path> [--is-dir] [--ignore-name <name>] [--rules <file>] [--flat] [--case-insensitive] [--json]
    #|  sievepath audit <path...> [--independent] [--ignore-name <name>] [--flat] [--case-insensitive] [--strict] [--json]
    #|  sievepath diff --before <file> --after <file> --dir <dir> [--scope <relative-dir>] [--deny-include <glob>] [--deny-ignore <glob>] [--flat] [--case-insensitive] [--json]
    #|
    #|In filter and explain, --rules overrides --ignore-name. In verify, choose only one.
    #|Run sievepath <command> --help for an example and exit codes.
  println(help)
}

///|
/// 防止遗漏参数值时吞掉后续开关，尤其是审计的 --strict。
fn has_option_value(args : Array[String], i : Int32) -> Bool {
  i + 1 < args.length() && args[i + 1] != "" && !args[i + 1].has_prefix("--")
}

///|
/// Only used after a successful parse. Neither option can be a value or
/// positional path. Keep the legacy override and machine-readable stdout.
fn warn_rule_override(args : Array[String]) -> Unit {
  if args.contains("--rules") && args.contains("--ignore-name") {
    host_write_stderr(
      args[0] +
      ": warning: --rules overrides --ignore-name and skips directory rules",
    )
  }
}

///|
/// 只记录单值选项的名称。按解析顺序检查，跳过参数值、审计目标、
/// 可累加的保护模式和幂等开关。verify 自有更严格的参数约束。
fn duplicate_single_option(seen : Map[String, Bool], option : String) -> Bool {
  match option {
    "--ignore-name"
    | "--rules"
    | "--before"
    | "--after"
    | "--dir"
    | "--scope" => {
      if seen.contains(option) {
        return true
      }
      seen[option] = true
      false
    }
    _ => false
  }
}

///|
priv struct FilterArgs {
  dir : String
  ignore_name : String
  rules_override : String
  options : @sieve.EvalOptions
  show_ignored : Bool
  as_json : Bool
}

///|
fn parse_filter(args : Array[String]) -> Result[FilterArgs, String] {
  let mut dir = ""
  let mut ignore_name = ".gitignore"
  let mut rules_override = ""
  let mut flat = false
  let mut case_insensitive = false
  let mut show_ignored = false
  let mut as_json = false

  let seen : Map[String, Bool] = Map([])
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if duplicate_single_option(seen, a) {
      return Err("duplicate argument: " + a)
    }
    if a == "--ignore-name" && has_option_value(args, i) {
      if !valid_ignore_name(args[i + 1]) {
        return Err(
          "--ignore-name expects a file name, not a path or reserved directory",
        )
      }
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--rules" && has_option_value(args, i) {
      rules_override = args[i + 1]
      i = i + 2
    } else if a == "--flat" {
      flat = true
      i = i + 1
    } else if a == "--case-insensitive" {
      case_insensitive = true
      i = i + 1
    } else if a == "--show-ignored" {
      show_ignored = true
      i = i + 1
    } else if a == "--json" {
      as_json = true
      i = i + 1
    } else if a == "" {
      return Err("filter requires a non-empty directory")
    } else if !a.has_prefix("-") && dir == "" {
      dir = a
      i = i + 1
    } else {
      return Err("unknown or incomplete option: " + a)
    }
  }
  if dir == "" {
    return Err("filter requires <dir>")
  }

  let options = cli_eval_options(flat, case_insensitive)
  Ok({ dir, ignore_name, rules_override, options, show_ignored, as_json, })
}

///|
fn run_filter(args : Array[String]) -> Int32 {
  let { dir, ignore_name, rules_override, options, show_ignored, as_json, } = match
    parse_filter(args) {
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
    Ok(parsed) => parsed
  }
  with_report_spool("filter", spool => {
    match scan_filter_rules(spool, dir, ignore_name, rules_override, options) {
      Err(error) => {
        host_write_stderr(error)
        1
      }
      Ok(rules) => {
        warn_rule_override(args)
        spool_filter_results(spool, rules, as_json, show_ignored)
        0
      }
    }
  })
}

///|
fn prepare_explain(args : Array[String]) -> Result[String, String] {
  let mut dir = ""
  let mut target_path = ""
  let mut is_dir = false
  let mut ignore_name = ".gitignore"
  let mut rules_override = ""
  let mut flat = false
  let mut case_insensitive = false
  let mut as_json = false

  let seen : Map[String, Bool] = Map([])
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if duplicate_single_option(seen, a) {
      return Err("duplicate argument: " + a)
    }
    if a == "--is-dir" {
      is_dir = true
      i = i + 1
    } else if a == "--ignore-name" && has_option_value(args, i) {
      if !valid_ignore_name(args[i + 1]) {
        return Err(
          "--ignore-name expects a file name, not a path or reserved directory",
        )
      }
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--rules" && has_option_value(args, i) {
      rules_override = args[i + 1]
      i = i + 2
    } else if a == "--flat" {
      flat = true
      i = i + 1
    } else if a == "--case-insensitive" {
      case_insensitive = true
      i = i + 1
    } else if a == "--json" {
      as_json = true
      i = i + 1
    } else if a == "" {
      return Err("explain requires a non-empty directory and path")
    } else if !a.has_prefix("-") && dir == "" {
      dir = a
      i = i + 1
    } else if !a.has_prefix("-") && target_path == "" {
      target_path = a
      i = i + 1
    } else {
      return Err("unknown or incomplete option: " + a)
    }
  }
  if dir == "" || target_path == "" {
    return Err("explain requires <dir> <path>")
  }

  let options = cli_eval_options(flat, case_insensitive)
  let detail = if rules_override != "" {
    let read_chunks = open_rule_reader()
    @sieve.explain_from_chunks(
      [@sieve.RuleFileLocation::new(rules_override, "")],
      target_path,
      read=(_, emit) => {
        read_chunks(rules_override, emit).map_err(err => {
          "failed to read rule file '" + rules_override + "': " + err
        })
      },
      is_dir~,
      options~,
    ).map_err(explain_read_message)
  } else {
    explain_directory(dir, ignore_name, target_path, is_dir~, options~)
  }

  detail.map(value => {
    if as_json {
      value.to_json_string()
    } else {
      value.to_text()
    }
  })
}

///|
fn run_explain(args : Array[String]) -> Int32 {
  match prepare_explain(args) {
    Err(error) => {
      host_write_stderr(error)
      1
    }
    Ok(output) => {
      warn_rule_override(args)
      println(output)
      0
    }
  }
}

///|
fn prepare_audit(args : Array[String]) -> Result[(Iter[String], Bool), String] {
  let targets : Array[String] = []
  let mut ignore_name = ".gitignore"
  let mut flat = false
  let mut case_insensitive = false
  let mut independent = false
  let mut strict = false
  let mut as_json = false

  let seen : Map[String, Bool] = Map([])
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if duplicate_single_option(seen, a) {
      return Err("duplicate argument: " + a)
    }
    if a == "--ignore-name" && has_option_value(args, i) {
      if !valid_ignore_name(args[i + 1]) {
        return Err(
          "--ignore-name expects a file name, not a path or reserved directory",
        )
      }
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--flat" {
      flat = true
      i = i + 1
    } else if a == "--case-insensitive" {
      case_insensitive = true
      i = i + 1
    } else if a == "--independent" {
      independent = true
      i = i + 1
    } else if a == "--strict" {
      strict = true
      i = i + 1
    } else if a == "--json" {
      as_json = true
      i = i + 1
    } else if a == "" {
      return Err("audit requires non-empty targets")
    } else if !a.has_prefix("-") {
      targets.push(a)
      i = i + 1
    } else {
      return Err("unknown or incomplete option: " + a)
    }
  }
  if targets.is_empty() {
    return Err("audit requires at least one rule file or directory")
  }

  let options = cli_eval_options(flat, case_insensitive)
  let (chunks, failed) = if independent {
    let projects = []
    for target in targets {
      match audit_targets([target], ignore_name, options) {
        Err(error) => return Err(target + ": " + error)
        Ok(report) => projects.push((target, report))
      }
    }
    let batch = @sieve.AuditBatch::new(projects)
    (
      if as_json {
        batch.json_chunks()
      } else {
        batch.text_chunks()
      },
      batch.failed(strict~),
    )
  } else {
    let report = match audit_targets(targets, ignore_name, options) {
      Ok(report) => report
      Err(error) => return Err(error)
    }
    (
      if as_json {
        report.json_chunks()
      } else {
        report.text_chunks()
      },
      report.has_errors() || (strict && report.warning_count > 0),
    )
  }
  Ok((chunks, failed))
}

///|
fn run_audit(args : Array[String]) -> Int32 {
  let (chunks, failed) = match prepare_audit(args) {
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
    Ok(result) => result
  }
  host_write_chunks(() => chunks.next().unwrap_or(""), true, () => (), error => {
    host_set_exit_code(1)
    host_write_stderr("audit: " + error)
  })
  if failed {
    2
  } else {
    0
  }
}

///|
fn audit_targets(
  targets : Array[String],
  ignore_name : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.AuditReport, String] {
  let rule_files : Array[CompiledInput] = []
  let read = open_rule_reader(whole_file_errors=true)
  for target in targets {
    if host_is_dir(target) {
      match scan_directory_rule_files(target, ignore_name, options) {
        Err(e) => return Err(e)
        Ok(files) => rule_files.append(files)
      }
    } else {
      match
        @sieve.RuleSet::from_chunks(
          emit => read(target, Some(emit)),
          file=target,
          options~,
        ) {
        Err(e) => return Err("failed to read '" + target + "': " + e)
        Ok(program) =>
          rule_files.push((@sieve.RuleFileLocation::new(target, ""), program))
      }
    }
  }
  @sieve.RuleSet::compose_shared(rule_files, options~).map(rs => rs.audit())
}

///|
priv struct DiffArgs {
  dir : String
  before_file : String
  after_file : String
  scope : String?
  options : @sieve.EvalOptions
  policy : @sieve.ImpactGuard?
  as_json : Bool
}

///|
fn parse_diff(args : Array[String]) -> Result[DiffArgs, String] {
  let deny_include = []
  let deny_ignore = []
  let mut before_file = ""
  let mut after_file = ""
  let mut dir = ""
  let mut scope : String? = None
  let mut flat = false
  let mut case_insensitive = false
  let mut as_json = false

  let seen : Map[String, Bool] = Map([])
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if duplicate_single_option(seen, a) {
      return Err("duplicate argument: " + a)
    }
    if (a == "--deny-include" || a == "--deny-ignore") &&
      has_option_value(args, i) {
      if a == "--deny-include" {
        deny_include.push(args[i + 1])
      } else {
        deny_ignore.push(args[i + 1])
      }
      i += 2
    } else if a == "--before" && has_option_value(args, i) {
      before_file = args[i + 1]
      i = i + 2
    } else if a == "--after" && has_option_value(args, i) {
      after_file = args[i + 1]
      i = i + 2
    } else if a == "--dir" && has_option_value(args, i) {
      dir = args[i + 1]
      i = i + 2
    } else if a == "--scope" && has_option_value(args, i) {
      scope = Some(args[i + 1])
      i = i + 2
    } else if a == "--flat" {
      flat = true
      i = i + 1
    } else if a == "--case-insensitive" {
      case_insensitive = true
      i = i + 1
    } else if a == "--json" {
      as_json = true
      i = i + 1
    } else {
      return Err("unknown or incomplete option: " + a)
    }
  }
  if before_file == "" || after_file == "" || dir == "" {
    return Err("diff requires --before <file> --after <file> --dir <dir>")
  }

  let options = cli_eval_options(flat, case_insensitive)
  let policy = if deny_include.is_empty() && deny_ignore.is_empty() {
    None
  } else {
    match
      @sieve.ImpactGuard::new(
        deny_ignore~,
        deny_include~,
        case_sensitive=options.case_sensitive,
      ) {
      Ok(value) => Some(value)
      Err(error) => return Err("diff: " + error)
    }
  }
  Ok({ dir, before_file, after_file, scope, options, policy, as_json, })
}

///|
fn run_diff(args : Array[String]) -> Int32 {
  let { dir, before_file, after_file, scope, options, policy, as_json, } = match
    parse_diff(args) {
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
    Ok(parsed) => parsed
  }
  match scope {
    None =>
      run_single_file_diff(
        dir, before_file, after_file, as_json, options, policy,
      )
    Some(scope) =>
      run_scoped_diff(
        dir, scope, before_file, after_file, as_json, options, policy,
      )
  }
}

///|
fn main {
  let raw_args = host_cli_args()
  let args : Array[String] = []
  for a in raw_args {
    args.push(a)
  }
  if args.is_empty() || args[0] == "--help" || args[0] == "-h" {
    if args.length() > 1 {
      host_write_stderr("global " + args[0] + " must be used alone")
      host_set_exit_code(1)
      return
    }
    print_usage()
    return
  }
  if args.length() == 2 && args[1] == "--help" && command_help(args[0]) {
    return
  }
  let code = match args[0] {
    "demo" => run_demo(args)
    "verify" => run_verify(args)
    "filter" => run_filter(args)
    "explain" => run_explain(args)
    "audit" => run_audit(args)
    "diff" => run_diff(args)
    other => {
      host_write_stderr("unknown command: " + other)
      print_usage()
      1
    }
  }
  if code != 0 {
    host_set_exit_code(code)
  }
}
