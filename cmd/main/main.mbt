///|
fn split_tab(line : String) -> Array[String] {
  let parts : Array[String] = []
  let buf = StringBuilder()
  for c in line {
    if c == '\t' {
      parts.push(buf.to_string())
      buf.reset()
    } else {
      buf.write_char(c)
    }
  }
  parts.push(buf.to_string())
  parts
}

///|
fn read_text_file(path : String) -> Result[String, String] {
  let raw = host_read_file(path)
  if raw.has_prefix("OK:") {
    let chars = raw.to_array()
    let buf = StringBuilder()
    for i = 3; i < chars.length(); i = i + 1 {
      buf.write_char(chars[i])
    }
    Ok(buf.to_string())
  } else if raw.has_prefix("ERR:") {
    let chars = raw.to_array()
    let buf = StringBuilder()
    for i = 4; i < chars.length(); i = i + 1 {
      buf.write_char(chars[i])
    }
    Err(buf.to_string())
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
) -> Result[ScannedDir, String] {
  let raw_items = host_scan_dir(root, ignore_name)
  if raw_items.length() == 1 && raw_items[0].has_prefix("ERR\t") {
    let parts = split_tab(raw_items[0])
    let msg = if parts.length() > 1 { parts[1] } else { "scan failed" }
    return Err(msg)
  }
  let entries : Array[@sieve.PathEntry] = []
  let rule_files : Array[@sieve.RuleFileInput] = []
  for item in raw_items {
    let parts = split_tab(item)
    if parts.is_empty() {
      continue
    }
    if parts[0] == "D" && parts.length() >= 2 {
      entries.push(@sieve.PathEntry::new(parts[1], is_dir=true))
    } else if parts[0] == "F" && parts.length() >= 2 {
      entries.push(@sieve.PathEntry::new(parts[1], is_dir=false))
    } else if parts[0] == "R" && parts.length() >= 4 {
      let scope_dir = parts[1]
      let rel_file = parts[2]
      let abs_file = parts[3]
      match read_text_file(abs_file) {
        Err(err) => return Err("failed to read " + abs_file + ": " + err)
        Ok(content) =>
          rule_files.push(
            @sieve.RuleFileInput::new(rel_file, scope_dir, content),
          )
      }
    }
  }
  Ok({ entries, rule_files, })
}

///|
fn load_single_rule_file(
  file_path : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.RuleSet, String] {
  match read_text_file(file_path) {
    Err(e) => Err("failed to read rule file '" + file_path + "': " + e)
    Ok(content) =>
      match @sieve.RuleSet::from_gitignore(content, file=file_path, options~) {
        Ok(rs) => Ok(rs)
        Err(e) => Err(e.message())
      }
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
    #|  sievepath diff --before <file> --after <file> --dir <dir> [--flat] [--case-insensitive] [--json]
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

  let options = @sieve.EvalOptions::new(
    prune_ignored_dirs=!flat,
    case_sensitive=!case_insensitive,
  )
  let scan_name = if rules_override == "" { ignore_name } else { "" }
  let scanned = match scan_real_dir(dir, scan_name) {
    Ok(s) => s
    Err(e) => {
      host_write_stderr(e)
      return 1
    }
  }
  let rules = if rules_override != "" {
    match load_single_rule_file(rules_override, options) {
      Ok(rs) => rs
      Err(e) => {
        host_write_stderr(e)
        return 1
      }
    }
  } else {
    match @sieve.RuleSet::from_files(scanned.rule_files, options~) {
      Ok(rs) => rs
      Err(e) => {
        host_write_stderr(e.message())
        return 1
      }
    }
  }

  let report = rules.filter_entries(scanned.entries)
  if as_json {
    println(report.to_json_string())
  } else {
    let list = if show_ignored { report.ignored } else { report.included }
    for item in list {
      let suffix = if item.is_dir { "/" } else { "" }
      println(item.path + suffix)
    }
  }
  0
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

  let options = @sieve.EvalOptions::new(
    prune_ignored_dirs=!flat,
    case_sensitive=!case_insensitive,
  )
  let rules = if rules_override != "" {
    match load_single_rule_file(rules_override, options) {
      Ok(rs) => rs
      Err(e) => {
        host_write_stderr(e)
        return 1
      }
    }
  } else {
    let scanned = match scan_real_dir(dir, ignore_name) {
      Ok(s) => s
      Err(e) => {
        host_write_stderr(e)
        return 1
      }
    }
    match @sieve.RuleSet::from_files(scanned.rule_files, options~) {
      Ok(rs) => rs
      Err(e) => {
        host_write_stderr(e.message())
        return 1
      }
    }
  }

  match rules.explain_detailed(target_path, is_dir~) {
    Err(e) => {
      host_write_stderr("invalid path: " + e.message())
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
      match scan_real_dir(target, ignore_name) {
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

  let options = @sieve.EvalOptions::new(
    prune_ignored_dirs=!flat,
    case_sensitive=!case_insensitive,
  )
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
fn run_diff(args : Array[String]) -> Int32 {
  let mut before_file = ""
  let mut after_file = ""
  let mut dir = ""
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

  let options = @sieve.EvalOptions::new(
    prune_ignored_dirs=!flat,
    case_sensitive=!case_insensitive,
  )
  let before_rs = match load_single_rule_file(before_file, options) {
    Ok(rs) => rs
    Err(e) => {
      host_write_stderr(e)
      return 1
    }
  }
  let after_rs = match load_single_rule_file(after_file, options) {
    Ok(rs) => rs
    Err(e) => {
      host_write_stderr(e)
      return 1
    }
  }
  let scanned = match scan_real_dir(dir, "") {
    Ok(s) => s
    Err(e) => {
      host_write_stderr(e)
      return 1
    }
  }
  let report = @sieve.compare_rulesets(before_rs, after_rs, scanned.entries)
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
