///|
struct Sample {
  wall_ms : Double
  peak_kib : Int32
  sha256 : String
}

///|
fn create_fixture(
  root : String,
  leaf_directories : Int32,
  files_per_leaf : Int32,
  explain~ : Bool = false,
) -> Array[String] {
  make_directory(root)
  let suffixes = ["txt", "log", "tmp", "trace"]
  let rules = [
    "pruned/", "!pruned/", "pruned/", "*.log", "*.tmp", "!important.tmp", "*.cache",
    "*.bak", "*.obj", "*.class", "*.pyc", "*.pyo", "*.swp", "*.map", "*.bak2", "*.orig",
    "*.min.js", "*.stamp", "*.dump", "*.prof",
  ]
  write_file("\{root}/.gitignore", rules.join("\n") + "\n")
  for group in 0..<8 {
    let directory = "\{root}/workspace/group-\{group}"
    make_directory(directory)
    let rules = "*.trace\n!keep.trace\n" +
      (if explain && group == 0 {
        "# Earlier sibling rule\n[invalid\n!file-0.txt\n"
      } else if explain && group == 1 {
        "*.txt\n!file-0.txt\n"
      } else {
        ""
      })
    write_file("\{directory}/.gitignore", rules)
  }
  let targets = []
  for leaf in 0..<leaf_directories {
    let section = if leaf % 4 == 0 { "pruned" } else { "active" }
    let directory = "workspace/group-\{leaf % 8}/\{section}/unit-\{leaf}/data"
    make_directory("\{root}/\{directory}")
    for index in 0..<files_per_leaf {
      let filename = if index == 2 {
        "important.tmp"
      } else {
        "file-\{index}.\{suffixes[index % suffixes.length()]}"
      }
      let relative = "\{directory}/\{filename}"
      write_file("\{root}/\{relative}", "example\n")
      if (leaf == 0 && index == 0) || (leaf == 1 && index < 3) {
        targets.push(relative)
      }
    }
  }
  targets
}

///|
fn measure(
  runner : String,
  bundle : String,
  directory : String,
  output : String,
  metrics : String,
  target~ : String = "",
) -> Sample {
  measure_command(
    runner,
    bundle,
    output,
    metrics,
    scan_command(directory, target),
  )
}

///|
fn scan_command(directory : String, target : String) -> FixedArray[String] {
  if target == "" {
    ["filter", directory, "--json"]
  } else {
    ["explain", directory, target, "--json"]
  }
}

///|
fn measure_command(
  runner : String,
  bundle : String,
  output : String,
  metrics : String,
  command : FixedArray[String],
  exit_code~ : Int32 = 0,
) -> Sample {
  let mut wall_ms = 0.0
  let mut peak_kib = 0
  timed_cli(runner, bundle, output, metrics, command, exit_code, (wall, peak) => {
    wall_ms = wall
    peak_kib = peak
  })
  guard peak_kib > 0 else { abort("Node did not report peak RSS") }
  { wall_ms, peak_kib, sha256: sha256(output), }
}

///|
let trials_per_build : Int32 = 5

///|
fn compare_trials(
  runner : String,
  before : String,
  after : String,
  directory : String,
  output : String,
  metrics : String,
  expected_hash : String,
  target~ : String = "",
) -> (Json, Json) {
  compare_command_trials(
    runner,
    before,
    after,
    output,
    metrics,
    expected_hash,
    scan_command(directory, target),
  )
}

///|
fn compare_command_trials(
  runner : String,
  before : String,
  after : String,
  output : String,
  metrics : String,
  expected_hash : String,
  command : FixedArray[String],
  exit_code~ : Int32 = 0,
) -> (Json, Json) {
  let bundles = [before, after]
  let samples : FixedArray[Array[Sample]] = [[], []]
  for trial in 0..<trials_per_build {
    for offset in 0..<bundles.length() {
      // Reverse the two builds on alternate trials.
      let index = (trial + offset) % bundles.length()
      let sample = measure_command(
        runner,
        bundles[index],
        output,
        metrics,
        command,
        exit_code~,
      )
      guard sample.sha256 == expected_hash else {
        abort("Timed CLI JSON differs for \{bundles[index]}")
      }
      samples[index].push(sample)
    }
  }
  (summarize(samples[0]), summarize(samples[1]))
}

///|
fn verify_explanations(
  before : String,
  after : String,
  directory : String,
  targets : Array[String],
) -> Unit {
  for target in targets {
    guard explain_bytes(before, directory, target) ==
      explain_bytes(after, directory, target) else {
      abort("Explain JSON differs for \{target}")
    }
  }
}

///|
fn summarize(samples : Array[Sample]) -> Json {
  let wall_times = samples.map(sample => sample.wall_ms)
  let peaks = samples.map(sample => sample.peak_kib)
  wall_times.sort()
  peaks.sort()
  let mid = samples.length() / 2
  {
    "medianWallMs": Json::number(wall_times[mid]),
    "medianPeakKiB": Json::number(peaks[mid].to_double()),
    "maxPeakKiB": Json::number(peaks[peaks.length() - 1].to_double()),
  }
}

///|
fn run_fixture(
  temp : String,
  name : String,
  leaf_directories : Int32,
  files_per_leaf : Int32,
  runner : String,
  before : String,
  after : String,
) -> Json {
  let directory = "\{temp}/\{name}"
  let targets = create_fixture(directory, leaf_directories, files_per_leaf)
  let output = "\{temp}/report.json"
  let metrics = "\{temp}/metrics.json"
  let before_warm = measure(runner, before, directory, output, metrics)
  let after_warm = measure(runner, after, directory, output, metrics)
  guard before_warm.sha256 == after_warm.sha256 else {
    abort("Warmup filter JSON differs")
  }
  verify_explanations(before, after, directory, targets)
  let (before_summary, after_summary) = compare_trials(
    runner,
    before,
    after,
    directory,
    output,
    metrics,
    before_warm.sha256,
  )
  {
    "fixture": Json::string(name),
    "dataFiles": Json::number((leaf_directories * files_per_leaf).to_double()),
    "leafDirectories": Json::number(leaf_directories.to_double()),
    "trialsPerBuild": Json::number(trials_per_build.to_double()),
    "explainCases": Json::number(targets.length().to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(before_warm.sha256),
    "before": before_summary,
    "after": after_summary,
  }
}

///|
fn main {
  let args = arguments()
  let mode = if args.length() == 4 { args[3] } else { "" }
  guard args.length() == 3 ||
    (
      args.length() == 4 &&
      (
        mode == "--explain" ||
        mode == "--explain-many-rules" ||
        mode == "--explain-large-rule-text" ||
        mode == "--explain-stream-rules" ||
        mode == "--explain-large-root" ||
        mode == "--diff" ||
        mode == "--audit" ||
        mode == "--audit-directories" ||
        mode == "--audit-output" ||
        mode == "--audit-negations"
      )
    ) else {
    abort(
      "Run node scripts/benchmark_filter.mjs <before.js> <after.js> [--explain|--explain-many-rules|--explain-large-rule-text|--explain-stream-rules|--explain-large-root|--diff|--audit|--audit-negations|--audit-output|--audit-directories]",
    )
  }
  let runner = args[0]
  let before = args[1]
  let after = args[2]
  guard host_is_file(before) && host_is_file(after) else {
    abort("Both CLI bundles are required")
  }
  with_temp_fixture(temp => {
    let host = host_info()
    let environment : Json = {
      "node": Json::string(host[0]),
      "platform": Json::string(host[1]),
      "cpu": Json::string(host[2]),
    }
    println(environment.stringify())
    if mode == "--explain-large-root" {
      run_large_root_explain(temp, runner, before, after)
    } else if mode == "--audit-directories" {
      run_directory_audit_fixture(temp, runner, before, after)
    } else if mode == "--audit-output" {
      run_audit_output_fixture(temp, runner, before, after)
    } else if mode == "--audit-negations" {
      for scoped in [false, true] {
        println(
          run_negation_fixture(temp, runner, before, after, scoped).stringify(),
        )
      }
    } else if mode == "--audit" {
      println(run_audit_fixture(temp, runner, before, after).stringify())
    } else if mode == "--diff" {
      println(
        run_diff_fixture(
          temp,
          "diff-legacy-shared-parents",
          128,
          256,
          runner,
          before,
          after,
          scoped=false,
        ).stringify(),
      )
      println(
        run_diff_fixture(
          temp,
          "diff-scoped-many-parents",
          2048,
          16,
          runner,
          before,
          after,
          scoped=true,
        ).stringify(),
      )
    } else if mode == "--explain-stream-rules" {
      for before_target in [true, false] {
        println(
          run_stream_rules_fixture(temp, runner, before, after, before_target).stringify(),
        )
      }
    } else if mode == "--explain-large-rule-text" {
      println(
        run_many_rules_fixture(
          temp,
          "large-rule-text",
          (160, 640),
          256,
          runner,
          before,
          after,
          large_rule_text=true,
        ).stringify(),
      )
    } else if mode == "--explain-many-rules" {
      println(
        run_many_rules_fixture(
          temp,
          "large-rule-files",
          (128, 128),
          384,
          runner,
          before,
          after,
        ).stringify(),
      )
      println(
        run_many_rules_fixture(
          temp,
          "many-rule-files",
          (1024, 1024),
          40,
          runner,
          before,
          after,
        ).stringify(),
      )
    } else {
      let run = if mode == "--explain" {
        run_explain_fixture
      } else {
        run_fixture
      }
      println(
        run(temp, "shared-parents", 128, 256, runner, before, after).stringify(),
      )
      println(
        run(temp, "sparse-parents", 6000, 1, runner, before, after).stringify(),
      )
    }
  })
}
