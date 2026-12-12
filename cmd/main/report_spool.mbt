///|
#external
type ReportSpool

///|
/// Node owns the temporary files, byte buffers, and stdout lifecycle.
extern "js" fn with_report_spool(
  command : String,
  run : (ReportSpool) -> Int32,
) -> Int32 =
  #| (command, run) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const os = require("node:os");
  #|   const { StringDecoder } = require("node:string_decoder");
  #|   const blockSize = 64 * 1024;
  #|   let cleanup = () => {};
  #|   const diagnose = (error) => {
  #|     process.stderr.write(command + ": " + (error.message || String(error)) + "\n");
  #|   };
  #|   try {
  #|     const tempRoot = fs.realpathSync(os.tmpdir());
  #|     const directory = fs.mkdtempSync(path.join(tempRoot, "sievepath-" + command + "-"));
  #|     function channel(name) {
  #|       const file = path.join(directory, name);
  #|       let fd, decoder, bytes;
  #|       let chunks = [], units = 0, offset = 0, started = false;
  #|       function take() {
  #|         const text = chunks.join("");
  #|         chunks = [];
  #|         units = 0;
  #|         return text;
  #|       }
  #|       function flush() {
  #|         if (units === 0) return;
  #|         if (fd === undefined) fd = fs.openSync(file, "wx+", 0o600);
  #|         fs.writeFileSync(fd, take(), "utf8");
  #|       }
  #|       return {
  #|         append(text) {
  #|           chunks.push(text);
  #|           units += text.length;
  #|           if (units >= blockSize) flush();
  #|         },
  #|         seal() {
  #|           if (fd !== undefined) flush();
  #|         },
  #|         read() {
  #|           if (!started) {
  #|             started = true;
  #|             if (fd === undefined) return take();
  #|             flush();
  #|             decoder = new StringDecoder("utf8");
  #|             bytes = Buffer.allocUnsafe(blockSize);
  #|           }
  #|           if (!decoder) return "";
  #|           for (;;) {
  #|             const count = fs.readSync(fd, bytes, 0, bytes.length, offset);
  #|             offset += count;
  #|             if (count === 0) {
  #|               const end = decoder.end();
  #|               decoder = undefined;
  #|               return end;
  #|             }
  #|             const text = decoder.write(bytes.subarray(0, count));
  #|             if (text) return text;
  #|           }
  #|         },
  #|         close() {
  #|           if (fd === undefined) return;
  #|           fs.closeSync(fd);
  #|           fd = undefined;
  #|           fs.unlinkSync(file);
  #|         },
  #|       };
  #|     }
  #|     const paths = channel("paths");
  #|     const output = [channel("section-0"), channel("section-1"), channel("section-2")];
  #|     let closed = false, started = false;
  #|     cleanup = () => {
  #|       if (closed) return;
  #|       closed = true;
  #|       process.removeListener("exit", cleanup);
  #|       if (fs.realpathSync(directory) !== directory) throw Error("temporary directory moved");
  #|       let failure;
  #|       for (const group of [paths, ...output]) {
  #|         try { group.close(); } catch (error) { failure ??= error; }
  #|       }
  #|       try { fs.rmdirSync(directory); } catch (error) { failure ??= error; }
  #|       if (failure) throw failure;
  #|     };
  #|     function failSpool(error) {
  #|       process.exitCode = 1;
  #|       diagnose(error);
  #|       try { cleanup(); } catch (closeError) { diagnose(closeError); }
  #|     }
  #|     process.once("exit", cleanup);
  #|     let input = "", cursor = 0;
  #|     const code = run({
  #|       directory,
  #|       appendPath: record => paths.append(record),
  #|       readPaths: () => {
  #|         const batch = [];
  #|         while (batch.length < 512) {
  #|           const boundary = input.indexOf("\0", cursor);
  #|           if (boundary !== -1) {
  #|             batch.push(input.slice(cursor, boundary));
  #|             cursor = boundary + 1;
  #|           } else {
  #|             const tail = input.slice(cursor);
  #|             const more = paths.read();
  #|             if (!more) {
  #|               if (tail !== "") throw Error("incomplete temporary path record");
  #|               paths.close();
  #|               input = "";
  #|               cursor = 0;
  #|               break;
  #|             }
  #|             input = tail + more;
  #|             cursor = 0;
  #|           }
  #|         }
  #|         return batch;
  #|       },
  #|       append: (group, text) => output[group].append(text),
  #|       read: group => output[group].read(),
  #|       schedule: step => {
  #|         started = true;
  #|         function runBatch() {
  #|           try {
  #|             if (step()) setImmediate(runBatch);
  #|           } catch (error) {
  #|             failSpool(error);
  #|           }
  #|         }
  #|         setImmediate(runBatch);
  #|       },
  #|       publish: (next, newline) => {
  #|         for (const group of output) group.seal();
  #|         const out = process.stdout;
  #|         let failed = false;
  #|         function fail(error) {
  #|           if (failed) return;
  #|           failed = true;
  #|           out.removeListener("drain", pump);
  #|           failSpool(error);
  #|         }
  #|         function pump() {
  #|           if (failed) return;
  #|           try {
  #|             for (;;) {
  #|               const chunk = next();
  #|               if (!chunk) {
  #|                 cleanup();
  #|                 if (newline) out.write("\n");
  #|                 return;
  #|               }
  #|               if (!out.write(chunk)) {
  #|                 out.once("drain", pump);
  #|                 return;
  #|               }
  #|             }
  #|           } catch (error) {
  #|             fail(error);
  #|           }
  #|         }
  #|         out.once("error", fail);
  #|         pump();
  #|       },
  #|     });
  #|     if (!started) cleanup();
  #|     return code;
  #|   } catch (error) {
  #|     diagnose(error);
  #|     try { cleanup(); } catch (closeError) { diagnose(closeError); }
  #|     return 1;
  #|   }
  #| }

///|
extern "js" fn ReportSpool::directory(self : ReportSpool) -> String =
  #| spool => spool.directory

///|
extern "js" fn ReportSpool::append_path(
  self : ReportSpool,
  record : String,
) -> Unit =
  #| (spool, record) => spool.appendPath(record)

///|
extern "js" fn ReportSpool::read_paths(
  self : ReportSpool,
) -> FixedArray[String] =
  #| spool => spool.readPaths()

///|
extern "js" fn ReportSpool::append(
  self : ReportSpool,
  group : Int32,
  text : String,
) -> Unit =
  #| (spool, group, text) => spool.append(group, text)

///|
extern "js" fn ReportSpool::read(self : ReportSpool, group : Int32) -> String =
  #| (spool, group) => spool.read(group)

///|
extern "js" fn ReportSpool::schedule(
  self : ReportSpool,
  step : () -> Bool,
) -> Unit =
  #| (spool, step) => spool.schedule(step)

///|
extern "js" fn ReportSpool::publish(
  self : ReportSpool,
  next : () -> String,
  newline : Bool,
) -> Unit =
  #| (spool, next, newline) => spool.publish(next, newline)

///|
fn ReportSpool::append_scan_entry(
  self : ReportSpool,
  row : FixedArray[String],
) -> Unit {
  // A real file name cannot contain NUL, even when it contains LF.
  self.append_path(row[0] + row[1] + "\u{0000}")
}

///|
fn ReportSpool::read_entries(self : ReportSpool) -> Array[@sieve.PathEntry] {
  let entries = []
  for row in self.read_paths() {
    entries.push(
      @sieve.PathEntry::new(
        row.exact_view(start=1).to_owned(),
        is_dir=row.has_prefix("D"),
      ),
    )
  }
  entries
}

///|
fn ReportSpool::chunks(self : ReportSpool, group : Int32) -> Iter[String] {
  Iter(() => {
    let chunk = self.read(group)
    if chunk == "" {
      None
    } else {
      Some(chunk)
    }
  })
}

///|
fn append_json_records(
  spool : ReportSpool,
  group : Int32,
  records : Iter[String],
  count : Int32,
) -> Int32 {
  let mut count = count
  for record in records {
    if count > 0 {
      spool.append(group, ",")
    }
    spool.append(group, record)
    count += 1
  }
  count
}
