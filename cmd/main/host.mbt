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
/// 文件字节只在回调期间可用，解码和输入校验由 MoonBit 处理。
extern "js" fn host_read_file(
  path : String,
  accept : (Bytes) -> Unit,
) -> String =
  #| (p, accept) => {
  #|   try {
  #|     accept(require("node:fs").readFileSync(p));
  #|     return "";
  #|   } catch (e) {
  #|     return e && e.message ? e.message : String(e);
  #|   }
  #| }

///|
/// 回调返回应留至下一块的尾部字节数，负值表示停止。文件结束时提交剩余字节。
extern "js" fn host_rule_reader() -> (String, (Bytes, Bool) -> Int32) -> String =
  #| () => {
  #|   const fs = require("node:fs");
  #|   const buffer = Buffer.allocUnsafe(64 * 1024);
  #|   const message = e => e && e.message ? e.message : String(e);
  #|   return (file, accept) => {
  #|     let fd;
  #|     let failure = "";
  #|     try {
  #|       fd = fs.openSync(file, "r");
  #|       let tail = 0;
  #|       for (;;) {
  #|         const length = fs.readSync(fd, buffer, tail, buffer.length - tail, null);
  #|         const end = tail + length;
  #|         if (!end) break;
  #|         tail = accept(buffer.subarray(0, end), length === 0);
  #|         if (tail < 0 || length === 0) break;
  #|         if (tail) buffer.copyWithin(0, end - tail, end);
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
extern "js" fn host_walk_entries(
  root : String,
  ignore_name : String,
  skip_directory : String,
  visit_paths~ : Bool,
  is_metadata : (String) -> Bool,
  rule_candidate : (String) -> Bool,
  visit : (FixedArray[String]) -> Unit,
) -> String =
  #| (root, ignoreName, skipDirectory, visitPaths, isMetadata, ruleCandidate, visit) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   let skip = "";
  #|   function walk(absDir, relPrefix) {
  #|     const entries = fs.readdirSync(absDir, { withFileTypes: true });
  #|     if (!visitPaths) {
  #|       let retained = 0;
  #|       for (const ent of entries) {
  #|         if (ent.isDirectory() || (ent.isFile() && ruleCandidate(ent.name))) {
  #|           entries[retained++] = ent;
  #|         }
  #|       }
  #|       entries.length = retained;
  #|     }
  #|     // A non-exact spelling only qualifies when the requested file resolves
  #|     // in this directory. Prefer an exact entry and never follow symlinks.
  #|     let aliasAvailable;
  #|     const isRule = name => {
  #|       if (!ignoreName || !ruleCandidate(name)) return false;
  #|       if (name === ignoreName) return true;
  #|       aliasAvailable ??= !entries.some(e => e.name === ignoreName) &&
  #|         fs.lstatSync(path.join(absDir, ignoreName), {throwIfNoEntry: false})?.isFile() === true;
  #|       return aliasAvailable;
  #|     };
  #|     if (entries.length > 1) {
  #|       entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  #|     }
  #|     for (const ent of entries) {
  #|       if (isMetadata(ent.name)) continue;
  #|       const isDir = ent.isDirectory();
  #|       if (!isDir && !ent.isFile()) continue;
  #|       const rel = relPrefix === "" ? ent.name : relPrefix + "/" + ent.name;
  #|       if (isDir) {
  #|         if (rel === skip) continue;
  #|         if (visitPaths) visit(["D", rel]);
  #|         walk(path.join(absDir, ent.name), rel);
  #|       } else {
  #|         if (isRule(ent.name)) {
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
