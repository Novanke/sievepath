///|
/// Host operations only: one temporary work tree per run, no shell commands.
extern "js" fn with_tree(run : (String, Int32) -> Unit) -> Unit =
  #| run => {
  #|   const fs = require("node:fs"), path = require("node:path");
  #|   const parent = fs.realpathSync(require("node:os").tmpdir());
  #|   const seed = Number(process.argv[2] ?? 20261218);
  #|   if (!Number.isInteger(seed) || seed < 1 || seed >= 2147483647)
  #|     throw Error("expected seed in 1..2147483646");
  #|   const root = fs.mkdtempSync(path.join(parent, "sievepath-parity-"));
  #|   try {
  #|     for (const key of Object.keys(process.env)) {
  #|       if (key.startsWith("GIT_")) delete process.env[key];
  #|     }
  #|     process.env.GIT_CONFIG_NOSYSTEM = "1";
  #|     process.env.GIT_CONFIG_GLOBAL = path.join(root,"empty-config");
  #|     require("node:child_process").execFileSync("git", ["init","-q","--template="], {cwd:root});
  #|     fs.writeFileSync(path.join(root,".git","empty-excludes"), "");
  #|     run(root, seed);
  #|   } finally {
  #|     if (fs.realpathSync(root) !== root || path.dirname(root) !== parent)
  #|       throw Error("fixture directory moved");
  #|     fs.rmSync(root, {recursive:true,force:true});
  #|   }
  #| }

///|
extern "js" fn write(root : String, rel : String, contents : String) -> Unit =
  #| (root, rel, contents) => {
  #|   const fs = require("node:fs"), path = require("node:path");
  #|   const file = path.join(root,rel);
  #|   fs.mkdirSync(path.dirname(file), {recursive:true});
  #|   fs.writeFileSync(file, contents, "utf8");
  #| }

///|
extern "js" fn git_query(
  root : String,
  input : String,
  fold : Bool,
  verbose : Bool,
) -> String =
  #| (root, input, fold, verbose) => {
  #|   const r = require("node:child_process").spawnSync("git",
  #|     ["-c", "core.excludesFile=.git/empty-excludes", "-c", "core.ignoreCase="+!!fold,
  #|      "check-ignore", "--no-index", ...(verbose ? ["-v","-n"] : []), "-z", "--stdin"], {cwd:root, input, encoding:"utf8"});
  #|   if (r.error || ![0,1].includes(r.status)) throw r.error ?? Error(r.stderr);
  #|   return r.stdout;
  #| }

///|
extern "js" fn filter_json(root : String, fold : Bool) -> String =
  #| (root, fold) => require("node:child_process").execFileSync(process.execPath,
  #|   ["_build/js/release/build/cmd/main/main.js", "filter", root, "--json",
  #|    ...(fold ? ["--case-insensitive"] : [])], {encoding:"utf8",maxBuffer:32*1024*1024})
