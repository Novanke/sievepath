///|
fn diff_scope_path(
  scope : String,
  options : @sieve.EvalOptions,
) -> Result[String, String] {
  if scope.has_prefix("/") ||
    (
      host_uses_windows_paths() &&
      (scope.has_prefix("\\") || scope.find_code_unit(0x3a) == Some(1))
    ) {
    return Err("diff scope must be relative to --dir: " + scope)
  }
  options
  .normalize_scope_path(scope)
  .map_err(error => "invalid diff scope: " + error.message())
}

///|
fn scan_scoped_diff_rules(
  dir : String,
  scope : String,
  before_program : @sieve.RuleSet,
  after_program : @sieve.RuleSet,
  options : @sieve.EvalOptions,
  skip_directory : String,
  visit_entry : (FixedArray[String]) -> Unit,
) -> Result[(@sieve.RuleSet, @sieve.RuleSet), String] {
  let canonical = match diff_scope_path(scope, options) {
    Ok(canonical) => canonical
    Err(error) => return Err(error)
  }
  let shared_rows : Array[FixedArray[String]] = []
  let mut position = if canonical == "" { 0 } else { -1 }
  let scan_error = host_walk_dir(
    dir,
    ".gitignore",
    skip_directory,
    visit_paths=true,
    row => {
      if row[0] == "R" {
        if row[1] != canonical {
          shared_rows.push(row)
        }
      } else {
        visit_entry(row)
        if row[0] == "D" && row[1] == canonical {
          // Same-depth scoped rule files keep the directory discovery order.
          position = shared_rows.length()
        }
      }
    },
  )
  if scan_error != "" {
    return Err(scan_error)
  }
  if position < 0 {
    return Err("diff scope is not a scanned directory: " + scope)
  }
  let shared = match read_scanned_rules(shared_rows, options) {
    Ok(shared) => shared
    Err(error) => return Err(error)
  }
  let logical_file = if canonical == "" {
    ".gitignore"
  } else {
    canonical + "/.gitignore"
  }
  let location = @sieve.RuleFileLocation::new(logical_file, canonical)
  shared.insert(position, (location, before_program))
  let before = match @sieve.RuleSet::compose_shared(shared, options~) {
    Ok(before) => before
    Err(error) => return Err(error)
  }
  shared[position] = (location, after_program)
  @sieve.RuleSet::compose_shared(shared, options~).map(after => (before, after))
}
