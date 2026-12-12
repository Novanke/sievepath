///|
/// 读取命令行参数（去除 node 路径与脚本路径）。
extern "js" fn host_cli_args() -> FixedArray[String] =
  #| () => process.argv.slice(2)

///|
/// 设置进程退出码。
extern "js" fn host_set_exit_code(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
/// 向标准错误流输出诊断信息。
extern "js" fn host_write_stderr(msg : String) -> Unit =
  #| (msg) => { process.stderr.write(msg + "\n"); }

///|
/// Write one chunk at a time and let stdout drain before requesting more.
extern "js" fn host_write_json(next_chunk : () -> String) -> Unit =
  #| (next) => {
  #|   const out = process.stdout;
  #|   let failed = false;
  #|   function fail(error) {
  #|     if (failed) return;
  #|     failed = true;
  #|     out.removeListener("drain", pump);
  #|     process.exitCode = 1;
  #|     process.stderr.write("failed to write filter JSON: " + error.message + "\n");
  #|   }
  #|   function pump() {
  #|     if (failed) return;
  #|     try {
  #|       for (;;) {
  #|         const chunk = next();
  #|         if (chunk === "") {
  #|           out.write("\n");
  #|           return;
  #|         }
  #|         if (!out.write(chunk)) {
  #|           out.once("drain", pump);
  #|           return;
  #|         }
  #|       }
  #|     } catch (error) {
  #|       fail(error);
  #|     }
  #|   }
  #|   out.once("error", fail);
  #|   pump();
  #| }

///|
/// 读取 UTF-8 文本文件；返回前缀 `OK:` 或 `ERR:` 以便纯 MoonBit 层安全处理。
extern "js" fn host_read_file(path : String) -> String =
  #| (p) => {
  #|   const fs = require("node:fs");
  #|   try {
  #|     return "OK:" + fs.readFileSync(p, "utf8");
  #|   } catch (e) {
  #|     return "ERR:" + (e && e.message ? e.message : String(e));
  #|   }
  #| }

///|
extern "js" fn host_uses_windows_paths() -> Bool =
  #| () => process.platform === "win32"

///|
/// 判断路径是否为存在的目录。
extern "js" fn host_is_dir(path : String) -> Bool =
  #| (p) => {
  #|   const fs = require("node:fs");
  #|   try {
  #|     return fs.statSync(p).isDirectory();
  #|   } catch (_) {
  #|     return false;
  #|   }
  #| }

///|
/// 返回固定字段的扫描记录，路径以完整字符串跨越宿主边界。
/// D/F 记录包含相对路径，R 记录包含作用域、相对路径和绝对路径。
/// 失败时返回一条带诊断信息的 ERR 记录。
extern "js" fn host_scan_dir(
  root : String,
  ignore_name : String,
) -> FixedArray[FixedArray[String]] =
  #| (root, ignoreName) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const out = [];
  #|   try {
  #|     if (!fs.statSync(root).isDirectory()) {
  #|       return [["ERR", "not a directory: " + root]];
  #|     }
  #|   } catch (e) {
  #|     return [["ERR", e && e.message ? e.message : String(e)]];
  #|   }
  #|   function walk(absDir, relPrefix) {
  #|     const entries = fs.readdirSync(absDir, { withFileTypes: true });
  #|     entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  #|     for (const ent of entries) {
  #|       if (ent.name === ".git") continue;
  #|       const rel = relPrefix === "" ? ent.name : relPrefix + "/" + ent.name;
  #|       const full = path.join(absDir, ent.name);
  #|       if (ent.isDirectory()) {
  #|         out.push(["D", rel]);
  #|         walk(full, rel);
  #|       } else if (ent.isFile()) {
  #|         if (ignoreName !== "" && ent.name === ignoreName) {
  #|           out.push(["R", relPrefix, rel, full]);
  #|         }
  #|         out.push(["F", rel]);
  #|       }
  #|     }
  #|   }
  #|   try {
  #|     walk(root, "");
  #|   } catch (e) {
  #|     return [["ERR", e && e.message ? e.message : String(e)]];
  #|   }
  #|   return out;
  #| }
