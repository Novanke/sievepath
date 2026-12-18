///|
/// Park–Miller with Schrage's decomposition: no clock or host PRNG, no overflow.
priv struct Generator {
  mut state : Int32
}

///|
fn Generator::pick(self : Generator, choices : Array[String]) -> String {
  let next = 16807 * (self.state % 127773) - 2836 * (self.state / 127773)
  self.state = if next > 0 { next } else { next + 2147483647 }
  choices[self.state % choices.length()]
}

///|
priv struct Fixture {
  prefix : String
  rules : Array[@sieve.RuleFileInput]
  files : Array[String]
}

///|
/// Use disjoint subtrees as independent projects so all paths fit in a
/// single NUL-delimited Git query per mode. Each has its own ignore scope.
fn generate(rng : Generator, index : Int32) -> Fixture {
  let branch = rng.pick(["src", "lib", "app", "docs", "模块"])
  let child = rng.pick(["tmp", "build", "data", "assets", "日志"])
  let deep = child + "/" + rng.pick(["daily", "v2", "nested", "子目录"])
  let ext = rng.pick(["log", "txt", "map", "wasm"])
  let suffix = "." + ext
  let patterns = [
    "[A]", "[!A]", "[Ab]", "[a-c]", "[A-Z]", "[[:upper:]]", "[[:digit:]]", "[!0-9]",
    "[[:lower:]]", "[A-z]", "?", "??", "???", "*p", "测*", "\\#keep", "\\!ok", "a*",
    "*.min", "\\A", "[\\A]", "[!Ab]", "[aA]", "[A-C]",
  ]
  let lines = []
  // Mix both path-dependent and basename rules. Cycle the lead atom to
  // guarantee coverage of uncommon syntax even on the short CI run.
  lines.push(patterns[index % patterns.length()] + suffix)
  let depth = rng.pick(["**/", "*/", "", "***/", "**/*/"])
  let second = rng.pick(patterns)
  lines.push(branch + "/" + depth + second + suffix)
  lines.push(rng.pick(["*.tmp", "**/drop.*", "/keep.*", "*/**/*.bak"]))
  lines.push(rng.pick(["!keep.*", "!**/keep.*", "!" + branch + "/keep.*"]))
  let scoped = [
    rng.pick([
      child + "/",
      child + "/*",
      child + "/**",
      child + "/*/",
      "*/**/*.tmp",
    ]),
    rng.pick([
      "!" + child + "/",
      "!" + deep + "/",
      "!" + child + "/keep.*",
      "!" + child + "/**/keep.*",
    ]),
    rng.pick(["!", ""]) + rng.pick(patterns) + suffix,
  ]
  let lower = [
    rng.pick(["*.tmp", "*" + suffix, "**/drop.*", "/keep.*"]),
    "!" + rng.pick(["keep.*", "**/keep.*", rng.pick(patterns) + suffix]),
  ]
  fn rule_file(scope : String, rules : Array[String]) -> @sieve.RuleFileInput {
    let file = if scope == "" { ".gitignore" } else { scope + "/.gitignore" }
    let eol = rng.pick(["\n", "\r\n"])
    let bom = rng.pick(["", "", "\u{feff}"])
    @sieve.RuleFileInput::new(file, scope, bom + rules.join(eol) + eol)
  }
  let files = []
  for
    folder in [
      "",
      branch + "/",
      branch + "/" + child + "/",
      branch + "/" + deep + "/",
    ] {
    // Avoid names that would collide on a case-insensitive filesystem.
    for
      stem in [
        rng.pick(["A", "a"]),
        rng.pick(["b", "B"]),
        rng.pick(["7", "_", "z"]),
        rng.pick(["é", "测", "🦊"]),
        "keep",
        rng.pick(["#keep", "!ok", "app.min", "two words"]),
      ] {
      files.push(folder + stem + suffix)
    }
    files.push(folder + rng.pick(["drop.tmp", "keep.tmp", "drop.bak"]))
  }
  {
    prefix: "project-\{index}/",
    rules: [
      rule_file("", lines),
      rule_file(branch, scoped),
      rule_file(branch + "/" + child, lower),
    ],
    files,
  }
}
