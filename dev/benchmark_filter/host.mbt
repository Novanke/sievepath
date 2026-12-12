///|
extern "js" fn arguments() -> FixedArray[String] =
  #| () => process.argv.slice(2)

///|
extern "js" fn host_info() -> FixedArray[String] =
  #| () => [process.version, process.platform, require("node:os").cpus()[0]?.model || ""]

///|
extern "js" fn host_is_file(file : String) -> Bool =
  #| file => require("node:fs").statSync(file, { throwIfNoEntry: false })?.isFile() ?? false

///|
extern "js" fn make_directory(directory : String) -> Unit =
  #| directory => { require("node:fs").mkdirSync(directory, { recursive: true }); }

///|
extern "js" fn write_file(file : String, content : String) -> Unit =
  #| (file, content) => { require("node:fs").writeFileSync(file, content, "utf8"); }

///|
extern "js" fn append_file(file : String, content : String) -> Unit =
  #| (file, content) => { require("node:fs").appendFileSync(file, content, "utf8"); }

///|
extern "js" fn read_file(file : String) -> String =
  #| file => require("node:fs").readFileSync(file, "utf8")

///|
extern "js" fn file_size(file : String) -> Int32 =
  #| file => require("node:fs").statSync(file).size

///|
extern "js" fn with_temp_fixture(run : (String) -> Unit) -> Unit =
  #| run => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const parent = fs.realpathSync(require("node:os").tmpdir());
  #|   const directory = fs.mkdtempSync(path.join(parent, "sievepath-bench-"));
  #|   try {
  #|     run(directory);
  #|   } finally {
  #|     if (fs.realpathSync(directory) !== directory || path.dirname(directory) !== parent) {
  #|       throw new Error("Benchmark fixture directory moved");
  #|     }
  #|     fs.rmSync(directory, { recursive: true, force: true });
  #|   }
  #| }

///|
extern "js" fn sha256(file : String) -> String =
  #| file => {
  #|   const fs = require("node:fs");
  #|   const fd = fs.openSync(file, "r");
  #|   const hash = require("node:crypto").createHash("sha256");
  #|   const buffer = Buffer.alloc(64 * 1024);
  #|   try {
  #|     for (let size; (size = fs.readSync(fd, buffer)) > 0;) {
  #|       hash.update(buffer.subarray(0, size));
  #|     }
  #|   } finally {
  #|     fs.closeSync(fd);
  #|   }
  #|   return hash.digest("hex");
  #| }

///|
extern "js" fn timed_cli(
  runner : String,
  bundle : String,
  output : String,
  metrics : String,
  command : FixedArray[String],
  exit_code : Int32,
  collect : (Double, Int32) -> Unit,
) -> Unit =
  #| (runner, bundle, output, metrics, command, exitCode, collect) => {
  #|   const fs = require("node:fs");
  #|   const { spawnSync } = require("node:child_process");
  #|   const fd = fs.openSync(output, "w");
  #|   const start = performance.now();
  #|   let result;
  #|   try {
  #|     result = spawnSync(process.execPath, [runner, "--measure", bundle, metrics, ...command], {
  #|       stdio: ["ignore", fd, "inherit"],
  #|     });
  #|   } finally {
  #|     fs.closeSync(fd);
  #|   }
  #|   const wallMs = performance.now() - start;
  #|   if (result.error) throw result.error;
  #|   if (result.status !== exitCode) {
  #|     throw new Error("Expected CLI status " + exitCode + ", got " + result.status + " for " + bundle);
  #|   }
  #|   const { maxRSS } = JSON.parse(fs.readFileSync(metrics, "utf8"));
  #|   collect(wallMs, maxRSS);
  #| }

///|
extern "js" fn explain_bytes(
  bundle : String,
  directory : String,
  target : String,
) -> String =
  #| (bundle, directory, target) => {
  #|   const { spawnSync } = require("node:child_process");
  #|   const result = spawnSync(process.execPath, [bundle, "explain", directory, target, "--json"]);
  #|   if (result.error) throw result.error;
  #|   if (result.status !== 0) throw new Error(result.stderr.toString());
  #|   return result.stdout.toString("base64");
  #| }
