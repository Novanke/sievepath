///|
fn verify_error(message : String) -> Int32 {
  host_write_stderr("verify: " + message)
  1
}

///|
fn run_verify(args : Array[String]) -> Int32 {
  let mut root = ""
  let mut policy_path = ""
  let mut ignore_name = ".gitignore"
  let mut rules_override = ""
  let mut flat = false
  let mut insensitive = false
  let mut as_json = false
  let mut i = 1
  let seen : Map[String, Bool] = Map([])
  while i < args.length() {
    let option = args[i]
    if seen.contains(option) {
      return verify_error("duplicate argument: " + option)
    }
    seen[option] = true
    match option {
      "--policy" | "--ignore-name" | "--rules" => {
        if !has_option_value(args, i) {
          return verify_error("missing value for " + option)
        }
        i += 1
        if option == "--policy" {
          policy_path = args[i]
        } else if option == "--rules" {
          rules_override = args[i]
        } else {
          ignore_name = args[i]
          if !valid_ignore_name(ignore_name) {
            return verify_error("--ignore-name expects a file name")
          }
        }
      }
      "--flat" => flat = true
      "--case-insensitive" => insensitive = true
      "--json" => as_json = true
      _ => {
        if root != "" || option == "" || option.has_prefix("-") {
          return verify_error("unexpected argument: " + option)
        }
        root = option
      }
    }
    i += 1
  }
  if policy_path == "" {
    return verify_error("expected --policy <file.json>")
  }
  if seen.contains("--ignore-name") && rules_override != "" {
    return verify_error("--rules and --ignore-name are mutually exclusive")
  }
  if root == "" {
    root = "."
  }
  let policy = match
    read_text_file(policy_path).bind(@sieve.ManifestPolicy::from_json_string) {
    Err(error) => return verify_error(policy_path + ": " + error)
    Ok(value) => value
  }
  let options = cli_eval_options(flat, insensitive)
  with_report_spool("verify", spool => {
    let rules = match
      scan_filter_rules(spool, root, ignore_name, rules_override, options) {
      Err(error) => return verify_error(error)
      Ok(value) => value
    }
    let batches = Iter(() => {
      let entries = spool.read_entries()
      if entries.is_empty() {
        None
      } else {
        Some(entries)
      }
    })
    let mut first = true
    let result = policy.verify_batches(rules, batches, hit => {
      if as_json {
        if !first {
          spool.append(0, ",")
        }
        spool.append(0, hit.to_json_string())
      } else {
        spool.append(0, "\n" + hit.to_text())
      }
      first = false
    })
    let summary = match result {
      Err(error) => return verify_error(error)
      Ok(value) => value
    }
    // No stdout before the last batch passes input validation.
    let chunks = if as_json {
      summary.json_chunks(spool.chunks(0))
    } else {
      Iter::singleton(summary.to_text()).concat(spool.chunks(0))
    }
    spool.schedule(() => {
      spool.publish(() => chunks.next().unwrap_or(""), true)
      false
    })
    if summary.passed() {
      0
    } else {
      2
    }
  })
}
