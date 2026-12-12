///|
/// 读取命令行参数（去除 node 路径与脚本路径）。
extern "js" fn host_cli_args() -> FixedArray[String] =
  #| () => process.argv.slice(2)

///|
/// 设置进程退出码。
extern "js" fn host_set_exit_code(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
/// stdout 背压解除后才请求下一块。延迟首次写出，让 CLI 先设置业务退出码。
extern "js" fn host_write_chunks(
  next : () -> String,
  newline : Bool,
  finish : () -> Unit,
  on_error : (String) -> Unit,
) -> Unit =
  #| (next, newline, finish, onError) => {
  #|   const out = process.stdout;
  #|   let failed = false;
  #|   function fail(error) {
  #|     if (failed) return;
  #|     failed = true;
  #|     out.removeListener("drain", pump);
  #|     onError(error.message || String(error));
  #|   }
  #|   function pump() {
  #|     if (failed) return;
  #|     try {
  #|       // Let pending write callbacks run even for sinks that never signal drain.
  #|       for (let count = 0; count < 8; count++) {
  #|         const chunk = next();
  #|         if (!chunk) {
  #|           finish();
  #|           if (newline) out.write("\n");
  #|           return;
  #|         }
  #|         if (!out.write(chunk)) {
  #|           out.once("drain", pump);
  #|           return;
  #|         }
  #|       }
  #|       setImmediate(pump);
  #|     } catch (error) {
  #|       fail(error);
  #|     }
  #|   }
  #|   out.once("error", fail);
  #|   setImmediate(pump);
  #| }

///|
/// 向标准错误流输出诊断信息。
extern "js" fn host_write_stderr(msg : String) -> Unit =
  #| (msg) => { process.stderr.write(msg + "\n"); }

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
/// 复用一个字节缓冲区读取规则文件，解码器保留跨块的 UTF-8 字节。
extern "js" fn host_rule_reader() -> (String, Bool, (String) -> Unit) -> String =
  #| () => {
  #|   const fs = require("node:fs");
  #|   const { StringDecoder } = require("node:string_decoder");
  #|   const buffer = Buffer.allocUnsafe(64 * 1024);
  #|   const message = e => e && e.message ? e.message : String(e);
  #|   return (file, decode, emit) => {
  #|     let fd;
  #|     let failure = "";
  #|     try {
  #|       fd = fs.openSync(file, "r");
  #|       const decoder = decode ? new StringDecoder("utf8") : null;
  #|       for (;;) {
  #|         const length = fs.readSync(fd, buffer, 0, buffer.length, null);
  #|         if (length === 0) break;
  #|         if (decoder) {
  #|           const text = decoder.write(buffer.subarray(0, length));
  #|           if (text !== "") emit(text);
  #|         }
  #|       }
  #|       if (decoder) {
  #|         const tail = decoder.end();
  #|         if (tail !== "") emit(tail);
  #|       }
  #|     } catch (e) {
  #|       failure = message(e);
  #|     } finally {
  #|       if (fd !== undefined) {
  #|         try { fs.closeSync(fd); } catch (e) { if (!failure) failure = message(e); }
  #|       }
  #|     }
  #|     return failure;
  #|   };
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
/// 按排序后的深度优先顺序访问扫描记录，路径以完整字符串跨越宿主边界。
/// D/F 记录包含相对路径，R 记录包含作用域、相对路径和绝对路径。
/// 只访问规则文件时，普通条目不会进入排序或递归期间保留的列表。
/// 返回空串表示成功。跳过当前筛选创建的临时目录。
extern "js" fn host_walk_dir(
  root : String,
  ignore_name : String,
  skip_directory : String,
  visit_paths~ : Bool,
  visit : (FixedArray[String]) -> Unit,
) -> String =
  #| (root, ignoreName, skipDirectory, visitPaths, visit) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   let skip = "";
  #|   function walk(absDir, relPrefix) {
  #|     const entries = fs.readdirSync(absDir, { withFileTypes: true });
  #|     if (!visitPaths) {
  #|       let retained = 0;
  #|       for (const ent of entries) {
  #|         if (ent.name !== ".git" &&
  #|             (ent.isDirectory() || (ent.name === ignoreName && ent.isFile()))) {
  #|           entries[retained++] = ent;
  #|         }
  #|       }
  #|       entries.length = retained;
  #|     }
  #|     if (entries.length > 1) {
  #|       entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  #|     }
  #|     for (const ent of entries) {
  #|       if (ent.name === ".git") continue;
  #|       const isDir = ent.isDirectory();
  #|       if (!isDir && !ent.isFile()) continue;
  #|       const rel = relPrefix === "" ? ent.name : relPrefix + "/" + ent.name;
  #|       if (isDir) {
  #|         if (rel === skip) continue;
  #|         if (visitPaths) visit(["D", rel]);
  #|         walk(path.join(absDir, ent.name), rel);
  #|       } else {
  #|         if (ignoreName !== "" && ent.name === ignoreName) {
  #|           visit(["R", relPrefix, rel, path.join(absDir, ent.name)]);
  #|         }
  #|         if (visitPaths) visit(["F", rel]);
  #|       }
  #|     }
  #|   }
  #|   try {
  #|     if (!fs.statSync(root).isDirectory()) return "not a directory: " + root;
  #|     if (skipDirectory !== "") {
  #|       skip = path.relative(fs.realpathSync(root), skipDirectory).split(path.sep).join("/");
  #|     }
  #|     walk(root, "");
  #|   } catch (e) {
  #|     return e && e.message ? e.message : String(e);
  #|   }
  #|   return "";
  #| }
