///|
// Metadata names are independent of the case mode used by pattern matching.
// Reserve both repositories and worktree pointer files on Windows.
fn is_git_metadata(name : String, windows~ : Bool) -> Bool {
  name == ".git" ||
  (windows && name.length() == 4 && name.equal_ignore_ascii_case(".git"))
}

///|
/// Discovery compares one literal directory entry. An impossible name
/// silently selects zero rules, including in strict audit mode.
fn valid_ignore_name(
  name : String,
  windows~ : Bool = host_uses_windows_paths(),
) -> Bool {
  if name == "" ||
    name == "." ||
    name == ".." ||
    is_git_metadata(name, windows~) {
    return false
  }
  for c in name {
    match c {
      '/' => return false
      '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' if windows => return false
      _ => if c.to_int() == 0 || (windows && c.to_int() < 32) { return false }
    }
  }
  true
}

///|
// Only Git's conventional rule name gets alias discovery. Explicit custom
// names keep their exact spelling, and an empty name disables discovery.
fn rule_name_predicate(requested : String, windows~ : Bool) -> (String) -> Bool {
  if windows && requested.equal_ignore_ascii_case(".gitignore") {
    name => {
      name.length() == requested.length() &&
      name.equal_ignore_ascii_case(requested)
    }
  } else {
    name => name == requested
  }
}

///|
fn host_walk_dir(
  root : String,
  ignore_name : String,
  skip_directory : String,
  visit_paths~ : Bool,
  visit : (FixedArray[String]) -> Unit,
) -> String {
  let windows = host_uses_windows_paths()
  host_walk_entries(
    root,
    ignore_name,
    skip_directory,
    visit_paths~,
    name => is_git_metadata(name, windows~),
    rule_name_predicate(ignore_name, windows~),
    visit,
  )
}
