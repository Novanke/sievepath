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
/// 递归遍历真实目录（跳过 `.git`，按字典序稳定排序），返回编码后的条目数组：
/// - `D\t<rel_posix>`：子目录
/// - `F\t<rel_posix>`：普通文件
/// - `R\t<scope_dir>\t<rel_posix>\t<abs_path>`：匹配 `ignore_name` 的规则文件
/// 若根目录不可读则返回单元素 `ERR\t<message>`。
extern "js" fn host_scan_dir(
  root : String,
  ignore_name : String,
) -> FixedArray[String] =
  #| (root, ignoreName) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const out = [];
  #|   try {
  #|     if (!fs.statSync(root).isDirectory()) {
  #|       return ["ERR\tnot a directory: " + root];
  #|     }
  #|   } catch (e) {
  #|     return ["ERR\t" + (e && e.message ? e.message : String(e))];
  #|   }
  #|   function walk(absDir, relPrefix) {
  #|     const entries = fs.readdirSync(absDir, { withFileTypes: true });
  #|     entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  #|     for (const ent of entries) {
  #|       if (ent.name === ".git") continue;
  #|       const rel = relPrefix === "" ? ent.name : relPrefix + "/" + ent.name;
  #|       const full = path.join(absDir, ent.name);
  #|       if (ent.isDirectory()) {
  #|         out.push("D\t" + rel);
  #|         walk(full, rel);
  #|       } else if (ent.isFile()) {
  #|         if (ignoreName !== "" && ent.name === ignoreName) {
  #|           out.push("R\t" + relPrefix + "\t" + rel + "\t" + full);
  #|         }
  #|         out.push("F\t" + rel);
  #|       }
  #|     }
  #|   }
  #|   try {
  #|     walk(root, "");
  #|   } catch (e) {
  #|     return ["ERR\t" + (e && e.message ? e.message : String(e))];
  #|   }
  #|   return out;
  #| }
