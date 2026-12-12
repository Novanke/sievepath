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
    write_file("\{directory}/.gitignore", "*.trace\n!keep.trace\n")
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
) -> Sample {
  let mut wall_ms = 0.0
  let mut peak_kib = 0
  timed_filter(runner, bundle, directory, output, metrics, (wall, peak) => {
    wall_ms = wall
    peak_kib = peak
  })
  guard peak_kib > 0 else { abort("Node did not report peak RSS") }
  { wall_ms, peak_kib, sha256: sha256(output), }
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
  for target in targets {
    guard explain_bytes(before, directory, target) ==
      explain_bytes(after, directory, target) else {
      abort("Explain JSON differs for \{target}")
    }
  }
  let trials = 5
  let bundles = [before, after]
  let samples : FixedArray[Array[Sample]] = [[], []]
  for trial in 0..<trials {
    for offset in 0..<bundles.length() {
      // Reverse the two builds on alternate trials.
      let index = (trial + offset) % bundles.length()
      let sample = measure(runner, bundles[index], directory, output, metrics)
      guard sample.sha256 == before_warm.sha256 else {
        abort("Timed filter JSON differs")
      }
      samples[index].push(sample)
    }
  }
  {
    "fixture": Json::string(name),
    "dataFiles": Json::number((leaf_directories * files_per_leaf).to_double()),
    "leafDirectories": Json::number(leaf_directories.to_double()),
    "trialsPerBuild": Json::number(trials.to_double()),
    "explainCases": Json::number(targets.length().to_double()),
    "resultBytes": Json::number(file_size(output).to_double()),
    "resultSha256": Json::string(before_warm.sha256),
    "before": summarize(samples[0]),
    "after": summarize(samples[1]),
  }
}

///|
fn main {
  let args = arguments()
  guard args.length() == 3 else {
    abort("Run node scripts/benchmark_filter.mjs <before.js> <after.js>")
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
    println(
      run_fixture(temp, "shared-parents", 128, 256, runner, before, after).stringify(),
    )
    println(
      run_fixture(temp, "sparse-parents", 6000, 1, runner, before, after).stringify(),
    )
  })
}
