///|
fn scan_filter_rules(
  spool : ReportSpool,
  root : String,
  ignore_name : String,
  rules_override : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.RuleSet, String] {
  let rule_rows : Array[FixedArray[String]] = []
  let scan_name = if rules_override == "" { ignore_name } else { "" }
  let error = host_walk_dir(
    root,
    scan_name,
    spool.directory(),
    visit_paths=true,
    row => {
      if row[0] == "R" {
        rule_rows.push(row)
      } else {
        spool.append_scan_entry(row)
      }
    },
  )
  if error != "" {
    return Err(error)
  }
  if rules_override != "" {
    return load_single_rule_file(rules_override, options)
  }
  read_scanned_rules(rule_rows).bind(rule_files => {
    @sieve.RuleSet::from_files(rule_files, options~).map_err(error => {
      error.message()
    })
  })
}

///|
fn spool_filter_results(
  spool : ReportSpool,
  rules : @sieve.RuleSet,
  as_json : Bool,
  show_ignored : Bool,
) -> Unit {
  let mut included_count = 0
  let mut ignored_count = 0
  let mut invalid_count = 0
  spool.schedule(() => {
    let entries = spool.read_entries()
    if entries.is_empty() {
      let chunks = if as_json {
        @sieve.filter_json_chunks(
          (included_count, ignored_count, invalid_count),
          (spool.chunks(0), spool.chunks(1), spool.chunks(2)),
        )
      } else {
        spool.chunks(0)
      }
      spool.publish(() => chunks.next().unwrap_or(""), as_json)
      return false
    }
    let report = rules.filter_entries(entries)
    if as_json {
      let (included, ignored, invalid) = report.json_records()
      included_count = append_json_records(spool, 0, included, included_count)
      ignored_count = append_json_records(spool, 1, ignored, ignored_count)
      invalid_count = append_json_records(spool, 2, invalid, invalid_count)
    } else {
      let selected = if show_ignored { report.ignored } else { report.included }
      for decision in selected {
        let suffix = if decision.is_dir { "/\n" } else { "\n" }
        spool.append(0, decision.path + suffix)
      }
    }
    true
  })
}
