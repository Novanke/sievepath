///|
fn verify_error(message : String) -> Int32 {
  host_write_stderr("verify: " + message)
  1
}

///|
priv struct VerifyPlan {
  root : String
  ignore_name : String
  rules_override : String
  options : @sieve.EvalOptions
  policy : @sieve.ManifestPolicy
  as_json : Bool
  explain : Bool
}

///|
fn prepare_verify(args : Array[String]) -> Result[VerifyPlan, String] {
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
      return Err("duplicate argument: " + option)
    }
    seen[option] = true
    match option {
      "--policy" | "--ignore-name" | "--rules" => {
        if !has_option_value(args, i) {
          return Err("missing value for " + option)
        }
        i += 1
        if option == "--policy" {
          policy_path = args[i]
        } else if option == "--rules" {
          rules_override = args[i]
        } else {
          ignore_name = args[i]
          if !valid_ignore_name(ignore_name) {
            return Err("--ignore-name expects a file name")
          }
        }
      }
      "--flat" => flat = true
      "--case-insensitive" => insensitive = true
      "--json" => as_json = true
      "--strict-contents" | "--explain" => ()
      _ => {
        if root != "" || option == "" || option.has_prefix("-") {
          return Err("unexpected argument: " + option)
        }
        root = option
      }
    }
    i += 1
  }
  if policy_path == "" {
    return Err("expected --policy <file.json>")
  }
  if seen.contains("--ignore-name") && rules_override != "" {
    return Err("--rules and --ignore-name are mutually exclusive")
  }
  if root == "" {
    root = "."
  }
  let policy = match
    read_text_file(policy_path).bind(@sieve.ManifestPolicy::from_json_string) {
    Err(error) => return Err(policy_path + ": " + error)
    Ok(value) => value
  }
  let options = cli_eval_options(flat, insensitive)
  Ok({
    root,
    ignore_name,
    rules_override,
    options,
    policy: if seen.contains("--strict-contents") {
      policy.with_strict_contents()
    } else {
      policy
    },
    as_json,
    explain: seen.contains("--explain"),
  })
}

///|
fn run_verify(args : Array[String]) -> Int32 {
  let { root, ignore_name, rules_override, options, policy, as_json, explain, } = match
    prepare_verify(args) {
    Err(error) => return verify_error(error)
    Ok(plan) => plan
  }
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
    let result = policy.check_batches(rules, batches, explain~, hit => {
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
    let check = match result {
      Err(error) => return verify_error(error)
      Ok(value) => value
    }
    // No stdout before the last batch passes input validation.
    let chunks = if as_json {
      check.json_chunks(spool.chunks(0))
    } else {
      Iter::singleton(check.to_text()).concat(spool.chunks(0))
    }
    spool.schedule(() => {
      spool.publish(() => chunks.next().unwrap_or(""), true)
      false
    })
    if check.summary.passed() {
      0
    } else {
      2
    }
  })
}
