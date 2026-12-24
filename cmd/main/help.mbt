///|
/// Recognize help only as a standalone argument. A stray flag in a CI
/// command must not turn an invalid invocation into a successful no-op.
fn command_help(command : String) -> Bool {
  let help = match command {
    "verify" =>
      (
        #|verify [dir] --policy <file.json> [--strict-contents] [--explain] [--html <new.html>] [--json]
        #|  Check included files. --strict-contents requires a file below dist/**.
        #|  --explain adds missing reasons to stdout. --html writes a separate offline review.
        #|  Choose a NEW file outside the scanned tree. Existing files are never replaced.
        #|  Example policy   {"required":["/LICENSE","dist/**"],"forbidden":[".env","*.key"]}
        #|  sievepath verify release --policy policy.json --strict-contents --html review.html
        #|  Exit 0 pass, 2 policy violation, 1 input or output error.
      )
    "demo" =>
      (
        #|demo [--html <new.html>]
        #|  Compare two rule sets on the same in-memory release. No directory scan.
        #|  sievepath demo --html walkthrough.html
        #|  Exit 0 example completed (intentional FAIL then PASS), 1 usage or write error.
      )
    "filter" =>
      (
        #|filter <dir> [--show-ignored] [--json]
        #|  List included files. Use --show-ignored to see excluded paths.
        #|  sievepath filter . --show-ignored --json
        #|  Exit 0 completed, 1 error.
      )
    "explain" =>
      (
        #|explain <dir> <path> [--is-dir] [--json]
        #|  Trace a path relative to the scanned directory, including blocked exceptions.
        #|  sievepath explain . dist/app.js --json
        #|  Exit 0 explained (including ignored), 1 error.
      )
    "audit" =>
      (
        #|audit <path...> [--independent] [--strict] [--json]
        #|  Find conflicting or invalid rules. Use --independent for unrelated projects.
        #|  sievepath audit . --strict
        #|  Exit 0 accepted, 2 errors or strict warnings, 1 input or output error.
      )
    "diff" =>
      (
        #|diff --dir <dir> --before <file> --after <file> [--scope <relative-dir>] [--json]
        #|  Compare two snapshots. Repeat --deny-include and --deny-ignore to protect paths.
        #|  sievepath diff --dir . --before old.ignore --after new.ignore --deny-include "*.key"
        #|  Exit 0 no protected changes, 2 protected changes, 1 error.
      )
    _ => return false
  }
  println(help)
  if command != "demo" {
    println("Run sievepath --help for shared matching and rule source options.")
  }
  true
}
