///|
fn valid_report_name(name : String) -> Bool {
  name.has_suffix(".html") && name != ".html" && !name.contains("\u{0000}")
}

///|
/// Stage alongside the destination. Hard linking is the no-replace commit
/// point. Never open a user-supplied destination for writing or cleanup.
extern "js" fn save_review(
  name : String,
  html : String,
  root : String,
) -> String =
  #| (name, html, root) => {
  #|   const fs = require("node:fs"), path = require("node:path");
  #|   let dir, temp, created = false, published = false, error = "";
  #|   try {
  #|     const target = path.resolve(name);
  #|     const parent = fs.realpathSync(path.dirname(target));
  #|     if (root) {
  #|       const rel = path.relative(fs.realpathSync(root),parent);
  #|       if (!path.isAbsolute(rel) && rel !== ".." && !rel.startsWith(".."+path.sep))
  #|         return "choose a report outside the scanned directory";
  #|     }
  #|     const base = path.basename(target);
  #|     if (base === ".html") return "invalid report filename";
  #|     if (process.platform === "win32" && base.includes(":")) return "invalid report filename";
  #|     dir = fs.mkdtempSync(path.join(parent, ".sievepath-review-"));
  #|     temp = path.join(dir,"page");
  #|     const fd = fs.openSync(temp, "wx", 0o600);
  #|     created = true;
  #|     try { fs.writeFileSync(fd, html, "utf8"); } finally { fs.closeSync(fd); }
  #|     fs.linkSync(temp,path.join(parent,base));
  #|     published = true;
  #|   } catch (e) {
  #|     error = e.code === "EEXIST" ? "report already exists, choose a new .html file"
  #|       : "cannot publish HTML (" + (e.code || "IO") + "), check directory permissions and hard link support";
  #|   } finally {
  #|     if (dir) {
  #|       try {
  #|         if (fs.realpathSync(dir) !== dir) throw Error("staging directory changed");
  #|         if (created) fs.unlinkSync(temp);
  #|         fs.rmdirSync(dir);
  #|       } catch {
  #|         error = (published ? "HTML published" : error) + " but staging cleanup failed";
  #|       }
  #|     }
  #|   }
  #|   return error;
  #| }

///|
extern "js" fn review_basename(name : String) -> String =
  #| name => { const p = require("node:path"); return p.basename(p.resolve(name)) || "/"; }
