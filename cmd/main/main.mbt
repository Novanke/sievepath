///|
fn read_text_file(path : String) -> Result[String, String] {
  let raw = host_read_file(path)
  if raw.strip_prefix("OK:") is Some(content) {
    Ok(content.to_owned())
  } else if raw.strip_prefix("ERR:") is Some(error) {
    Err(error.to_owned())
  } else {
    Err("unexpected host read response")
  }
}

///|
struct ScannedDir {
  entries : Array[@sieve.PathEntry]
  rule_files : Array[@sieve.RuleFileInput]
}

///|
fn scan_real_dir(
  root : String,
  ignore_name : String,
  visit_paths~ : Bool,
) -> Result[ScannedDir, String] {
  let entries : Array[@sieve.PathEntry] = []
  let rule_rows : Array[FixedArray[String]] = []
  let error = host_walk_dir(root, ignore_name, "", visit_paths~, row => {
    if row[0] == "R" {
      rule_rows.push(row)
    } else {
      entries.push(@sieve.PathEntry::new(row[1], is_dir=row[0] == "D"))
    }
  })
  if error != "" {
    return Err(error)
  }
  read_scanned_rules(rule_rows).map(rule_files => { entries, rule_files, })
}

///|
// Read rule files only after traversal so scan errors keep priority.
fn read_scanned_rules(
  rows : Array[FixedArray[String]],
) -> Result[Array[@sieve.RuleFileInput], String] {
  let rule_files : Array[@sieve.RuleFileInput] = []
  for parts in rows {
    match read_scanned_rule(parts) {
      Err(err) => return Err(err)
      Ok(rules) => rule_files.push(rules)
    }
  }
  Ok(rule_files)
}

///|
fn read_scanned_rule(
  parts : FixedArray[String],
) -> Result[@sieve.RuleFileInput, String] {
  let scope_dir = parts[1]
  let rel_file = parts[2]
  read_scanned_rule_text(parts).map(content => {
    @sieve.RuleFileInput::new(rel_file, scope_dir, content)
  })
}

///|
fn read_scanned_rule_text(parts : FixedArray[String]) -> Result[String, String] {
  let abs_file = parts[3]
  read_text_file(abs_file).map_err(err => {
    "failed to read " + abs_file + ": " + err
  })
}

///|
fn open_rule_reader() -> (String, ((String) -> Unit)?) -> Result[Unit, String] {
  let read = host_rule_reader()
  (file, emit) => {
    let error = match emit {
      Some(write) => read(file, true, write)
      None => read(file, false, _ => ())
    }
    if error == "" {
      Ok(())
    } else {
      Err(error)
    }
  }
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
fn read_rule_snapshot(file_path : String) -> Result[String, String] {
  read_text_file(file_path).map_err(error => {
    "failed to read rule file '" + file_path + "': " + error
  })
}

///|
fn load_single_rule_file(
  file_path : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.RuleSet, String] {
  read_rule_snapshot(file_path).bind(content => {
    @sieve.RuleSet::from_gitignore(content, file=file_path, options~).map_err(error => {
      error.message()
    })
  })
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
    #|  sievepath filter <dir> [--ignore-name <name>] [--rules <file>] [--flat] [--case-insensitive] [--show-ignored] [--json]
    #|  sievepath explain <dir> <path> [--is-dir] [--ignore-name <name>] [--rules <file>] [--flat] [--case-insensitive] [--json]
    #|  sievepath audit <path...> [--ignore-name <name>] [--flat] [--case-insensitive] [--strict] [--json]
    #|  sievepath diff --before <file> --after <file> --dir <dir> [--scope <relative-dir>] [--flat] [--case-insensitive] [--json]
  println(help)
}

///|
fn run_filter(args : Array[String]) -> Int32 {
  let mut dir = ""
  let mut ignore_name = ".gitignore"
  let mut rules_override = ""
  let mut flat = false
  let mut case_insensitive = false
  let mut show_ignored = false
  let mut as_json = false

  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--ignore-name" && i + 1 < args.length() {
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--rules" && i + 1 < args.length() {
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
    } else if !a.has_prefix("-") && dir == "" {
      dir = a
      i = i + 1
    } else {
      host_write_stderr("unknown or incomplete option: " + a)
      return 1
    }
  }
  if dir == "" {
    host_write_stderr("filter requires <dir>")
    return 1
  }

  let options = cli_eval_options(flat, case_insensitive)
  with_filter_spool(spool => {
    match scan_filter_rules(spool, dir, ignore_name, rules_override, options) {
      Err(error) => {
        host_write_stderr(error)
        1
      }
      Ok(rules) => {
        spool_filter_results(spool, rules, as_json, show_ignored)
        0
      }
    }
  })
}

///|
fn run_explain(args : Array[String]) -> Int32 {
  let mut dir = ""
  let mut target_path = ""
  let mut is_dir = false
  let mut ignore_name = ".gitignore"
  let mut rules_override = ""
  let mut flat = false
  let mut case_insensitive = false
  let mut as_json = false

  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--is-dir" {
      is_dir = true
      i = i + 1
    } else if a == "--ignore-name" && i + 1 < args.length() {
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--rules" && i + 1 < args.length() {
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
    } else if !a.has_prefix("-") && dir == "" {
      dir = a
      i = i + 1
    } else if !a.has_prefix("-") && target_path == "" {
      target_path = a
      i = i + 1
    } else {
      host_write_stderr("unknown or incomplete option: " + a)
      return 1
    }
  }
  if dir == "" || target_path == "" {
    host_write_stderr("explain requires <dir> <path>")
    return 1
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

  match detail {
    Err(e) => {
      host_write_stderr(e)
      1
    }
    Ok(detail) => {
      if as_json {
        println(detail.to_json_string())
      } else {
        println(detail.to_text())
      }
      0
    }
  }
}

///|
fn run_audit(args : Array[String]) -> Int32 {
  let targets : Array[String] = []
  let mut ignore_name = ".gitignore"
  let mut flat = false
  let mut case_insensitive = false
  let mut strict = false
  let mut as_json = false

  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--ignore-name" && i + 1 < args.length() {
      ignore_name = args[i + 1]
      i = i + 2
    } else if a == "--flat" {
      flat = true
      i = i + 1
    } else if a == "--case-insensitive" {
      case_insensitive = true
      i = i + 1
    } else if a == "--strict" {
      strict = true
      i = i + 1
    } else if a == "--json" {
      as_json = true
      i = i + 1
    } else if !a.has_prefix("-") {
      targets.push(a)
      i = i + 1
    } else {
      host_write_stderr("unknown or incomplete option: " + a)
      return 1
    }
  }
  if targets.is_empty() {
    host_write_stderr("audit requires at least one rule file or directory")
    return 1
  }

  let rule_files : Array[@sieve.RuleFileInput] = []
  for target in targets {
    if host_is_dir(target) {
      match scan_real_dir(target, ignore_name, visit_paths=false) {
        Err(e) => {
          host_write_stderr(e)
          return 1
        }
        Ok(scanned) =>
          for rf in scanned.rule_files {
            rule_files.push(rf)
          }
      }
    } else {
      match read_text_file(target) {
        Err(e) => {
          host_write_stderr("failed to read '" + target + "': " + e)
          return 1
        }
        Ok(content) =>
          rule_files.push(@sieve.RuleFileInput::new(target, "", content))
      }
    }
  }

  let options = cli_eval_options(flat, case_insensitive)
  let rules = match @sieve.RuleSet::from_files(rule_files, options~) {
    Ok(rs) => rs
    Err(e) => {
      host_write_stderr(e.message())
      return 1
    }
  }
  let report = rules.audit()
  if as_json {
    println(report.to_json_string())
  } else {
    println(report.to_text())
  }
  if report.has_errors() || (strict && report.warning_count > 0) {
    2
  } else {
    0
  }
}

///|
fn compare_single_rule_files(
  dir : String,
  before_file : String,
  after_file : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.ImpactReport, String] {
  let before = match load_single_rule_file(before_file, options) {
    Ok(before) => before
    Err(error) => return Err(error)
  }
  let after = match load_single_rule_file(after_file, options) {
    Ok(after) => after
    Err(error) => return Err(error)
  }
  scan_real_dir(dir, "", visit_paths=true).map(scanned => {
    @sieve.compare_rulesets(before, after, scanned.entries)
  })
}

///|
fn run_diff(args : Array[String]) -> Int32 {
  let mut before_file = ""
  let mut after_file = ""
  let mut dir = ""
  let mut scope : String? = None
  let mut flat = false
  let mut case_insensitive = false
  let mut as_json = false

  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--before" && i + 1 < args.length() {
      before_file = args[i + 1]
      i = i + 2
    } else if a == "--after" && i + 1 < args.length() {
      after_file = args[i + 1]
      i = i + 2
    } else if a == "--dir" && i + 1 < args.length() {
      dir = args[i + 1]
      i = i + 2
    } else if a == "--scope" && i + 1 < args.length() {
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
      host_write_stderr("unknown or incomplete option: " + a)
      return 1
    }
  }
  if before_file == "" || after_file == "" || dir == "" {
    host_write_stderr(
      "diff requires --before <file> --after <file> --dir <dir>",
    )
    return 1
  }

  let options = cli_eval_options(flat, case_insensitive)
  let impact = match scope {
    None => compare_single_rule_files(dir, before_file, after_file, options)
    Some(scope) =>
      read_rule_snapshot(before_file).bind(before => {
        read_rule_snapshot(after_file).bind(after => {
          compare_scoped_directory(dir, scope, before, after, options)
        })
      })
  }
  let report = match impact {
    Ok(report) => report
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
  }
  if as_json {
    println(report.to_json_string())
  } else {
    println(report.to_text())
  }
  0
}

///|
fn main {
  let raw_args = host_cli_args()
  let args : Array[String] = []
  for a in raw_args {
    args.push(a)
  }
  if args.is_empty() || args[0] == "--help" || args[0] == "-h" {
    print_usage()
    return
  }
  let code = match args[0] {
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
