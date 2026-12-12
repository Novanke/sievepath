///|
fn scan_filter_rules(
  spool : FilterSpool,
  root : String,
  ignore_name : String,
  rules_override : String,
  options : @sieve.EvalOptions,
) -> Result[@sieve.RuleSet, String] {
  let rule_rows : Array[FixedArray[String]] = []
  let scan_name = if rules_override == "" { ignore_name } else { "" }
  let error = host_walk_dir(root, scan_name, spool.directory(), row => {
    if row[0] == "R" {
      rule_rows.push(row)
    } else {
      // A real file name cannot contain NUL, even when it contains LF.
      spool.append_path(row[0] + row[1] + "\u{0000}")
    }
  })
  if error != "" {
    return Err(error)
  }
  if rules_override != "" {
    return load_single_rule_file(rules_override, options)
  }
  let rule_files = []
  for row in rule_rows {
    match read_scanned_rule(row) {
      Err(error) => return Err(error)
      Ok(file) => rule_files.push(file)
    }
  }
  @sieve.RuleSet::from_files(rule_files, options~).map_err(error => {
    error.message()
  })
}

///|
fn append_json_records(
  spool : FilterSpool,
  group : Int32,
  records : Iter[String],
  count : Int32,
) -> Int32 {
  let mut count = count
  for record in records {
    if count > 0 {
      spool.append(group, ",")
    }
    spool.append(group, record)
    count += 1
  }
  count
}

///|
fn FilterSpool::chunks(self : FilterSpool, group : Int32) -> Iter[String] {
  Iter(() => {
    let chunk = self.read(group)
    if chunk == "" {
      None
    } else {
      Some(chunk)
    }
  })
}

///|
fn spool_filter_results(
  spool : FilterSpool,
  rules : @sieve.RuleSet,
  as_json : Bool,
  show_ignored : Bool,
) -> Unit {
  let mut included_count = 0
  let mut ignored_count = 0
  let mut invalid_count = 0
  spool.schedule(() => {
    let rows = spool.read_paths()
    if rows.is_empty() {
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
    let entries = []
    for row in rows {
      entries.push(
        @sieve.PathEntry::new(
          row.exact_view(start=1).to_owned(),
          is_dir=row.has_prefix("D"),
        ),
      )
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
