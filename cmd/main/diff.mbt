///|
fn checked_diff(
  spool : ReportSpool,
  before : @sieve.RuleSet,
  after : @sieve.RuleSet,
  as_json : Bool,
  policy : @sieve.ImpactGuard?,
) -> Int32 {
  if policy is Some(_) {
    for (label, rules) in [("before", before), ("after", after)] {
      if !rules.parse_issues.is_empty() {
        let issue = rules.parse_issues[0]
        host_write_stderr(
          "diff: \{label} \{issue.source.file}:\{issue.source.line}: " +
          issue.error.message(),
        )
        return 1
      }
    }
  }
  spool_diff_results(spool, before, after, as_json, policy)
  0
}

///|
fn guarded_chunks(
  count : Int32,
  risks : Iter[String],
  impact : Iter[String],
  json : Bool,
) -> Iter[String] {
  if json {
    Iter::singleton("{\"risk_count\":\{count},\"risks\":[")
    .concat(risks)
    .concat(Iter::singleton("],\"impact\":"))
    .concat(impact)
    .concat(Iter::singleton("}"))
  } else {
    Iter::singleton("Protected changes: \{count}\n")
    .concat(risks)
    .concat(impact)
  }
}

///|
fn spool_diff_results(
  spool : ReportSpool,
  before : @sieve.RuleSet,
  after : @sieve.RuleSet,
  as_json : Bool,
  policy : @sieve.ImpactGuard?,
) -> Unit {
  let mut risk_count = 0
  let mut total_entries = 0
  let mut unchanged_included = 0
  let mut unchanged_ignored = 0
  let mut newly_ignored = 0
  let mut newly_included = 0
  let mut invalid_count = 0
  spool.schedule(() => {
    let entries = spool.read_entries()
    if entries.is_empty() {
      let counts : @sieve.ImpactCounts = {
        total_entries,
        unchanged_included,
        unchanged_ignored,
        newly_ignored,
        newly_included,
      }
      let chunks = if as_json {
        @sieve.impact_json_chunks(
          counts,
          (spool.chunks(0), spool.chunks(1), spool.chunks(2)),
        )
      } else {
        @sieve.impact_text_chunks(counts, (spool.chunks(0), spool.chunks(1)))
      }
      let output = if policy is Some(_) {
        if risk_count > 0 {
          host_set_exit_code(2)
        }
        guarded_chunks(risk_count, spool.chunks(3), chunks, as_json)
      } else {
        chunks
      }
      spool.publish(() => output.next().unwrap_or(""), true)
      return false
    }
    let report = @sieve.compare_rulesets(before, after, entries)
    if policy is Some(protection) {
      match protection.check(report) {
        Err(error) => {
          host_write_stderr("diff: " + error)
          host_set_exit_code(1)
          spool.publish(() => "", false)
          return false
        }
        Ok(risks) =>
          if as_json {
            risk_count = append_json_records(
              spool,
              3,
              risks.iter().map(r => r.to_json_string()),
              risk_count,
            )
          } else {
            for risk in risks {
              spool.append(3, risk.to_text() + "\n")
            }
            risk_count += risks.length()
          }
      }
    }
    total_entries += report.total_entries
    unchanged_included += report.unchanged_included
    unchanged_ignored += report.unchanged_ignored
    if as_json {
      let (ignored, included, invalid) = report.json_records()
      newly_ignored = append_json_records(spool, 0, ignored, newly_ignored)
      newly_included = append_json_records(spool, 1, included, newly_included)
      invalid_count = append_json_records(spool, 2, invalid, invalid_count)
    } else {
      let (ignored, included) = report.text_records()
      for row in ignored {
        spool.append(0, row)
      }
      for row in included {
        spool.append(1, row)
      }
      newly_ignored += report.newly_ignored.length()
      newly_included += report.newly_included.length()
    }
    true
  })
}

///|
fn run_single_file_diff(
  dir : String,
  before_file : String,
  after_file : String,
  as_json : Bool,
  options : @sieve.EvalOptions,
  policy : @sieve.ImpactGuard?,
) -> Int32 {
  let before = match load_single_rule_file(before_file, options) {
    Ok(before) => before
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
  }
  let after = match load_single_rule_file(after_file, options) {
    Ok(after) => after
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
  }
  with_report_spool("diff", spool => {
    let error = host_walk_dir(dir, "", spool.directory(), visit_paths=true, row => {
      spool.append_scan_entry(row)
    })
    if error != "" {
      host_write_stderr(error)
      return 1
    }
    checked_diff(spool, before, after, as_json, policy)
  })
}

///|
fn run_scoped_diff(
  dir : String,
  scope : String,
  before_file : String,
  after_file : String,
  as_json : Bool,
  options : @sieve.EvalOptions,
  policy : @sieve.ImpactGuard?,
) -> Int32 {
  let snapshots = load_single_rule_file(before_file, options).bind(before => {
    load_single_rule_file(after_file, options).map(after => (before, after))
  })
  let (before, after) = match snapshots {
    Ok(snapshots) => snapshots
    Err(error) => {
      host_write_stderr(error)
      return 1
    }
  }
  with_report_spool("diff", spool => {
    match
      scan_scoped_diff_rules(
        dir,
        scope,
        before,
        after,
        options,
        spool.directory(),
        row => spool.append_scan_entry(row),
      ) {
      Ok((old_rules, new_rules)) =>
        checked_diff(spool, old_rules, new_rules, as_json, policy)
      Err(error) => {
        host_write_stderr(error)
        1
      }
    }
  })
}
