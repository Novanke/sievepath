///|
#external
type FilterSpool

///|
/// Node owns the temporary files, byte buffers, and stdout lifecycle.
extern "js" fn with_filter_spool(run : (FilterSpool) -> Int32) -> Int32 =
  #| (run) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   const os = require("node:os");
  #|   const { StringDecoder } = require("node:string_decoder");
  #|   const blockSize = 64 * 1024;
  #|   let cleanup = () => {};
  #|   const diagnose = (error) => {
  #|     process.stderr.write("filter: " + (error.message || String(error)) + "\n");
  #|   };
  #|   try {
  #|     const tempRoot = fs.realpathSync(os.tmpdir());
  #|     const directory = fs.mkdtempSync(path.join(tempRoot, "sievepath-filter-"));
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
  #|     const output = [channel("included"), channel("ignored"), channel("invalid")];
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
  #|     function failFilter(error) {
  #|       process.exitCode = 1;
  #|       diagnose(error);
  #|       try { cleanup(); } catch (closeError) { diagnose(closeError); }
  #|     }
  #|     process.once("exit", cleanup);
  #|     let input = "", cursor = 0;
  #|     const code = run({
  #|       directory,
  #|       appendPath: record => paths.append(JSON.stringify(record) + "\n"),
  #|       readPaths: () => {
  #|         const batch = [];
  #|         while (batch.length < 512) {
  #|           const newline = input.indexOf("\n", cursor);
  #|           if (newline !== -1) {
  #|             batch.push(JSON.parse(input.slice(cursor, newline)));
  #|             cursor = newline + 1;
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
  #|             failFilter(error);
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
  #|           failFilter(error);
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
extern "js" fn FilterSpool::directory(self : FilterSpool) -> String =
  #| spool => spool.directory

///|
extern "js" fn FilterSpool::append_path(
  self : FilterSpool,
  record : FixedArray[String],
) -> Unit =
  #| (spool, record) => spool.appendPath(record)

///|
extern "js" fn FilterSpool::read_paths(
  self : FilterSpool,
) -> FixedArray[FixedArray[String]] =
  #| spool => spool.readPaths()

///|
extern "js" fn FilterSpool::append(
  self : FilterSpool,
  group : Int32,
  text : String,
) -> Unit =
  #| (spool, group, text) => spool.append(group, text)

///|
extern "js" fn FilterSpool::read(self : FilterSpool, group : Int32) -> String =
  #| (spool, group) => spool.read(group)

///|
extern "js" fn FilterSpool::schedule(
  self : FilterSpool,
  step : () -> Bool,
) -> Unit =
  #| (spool, step) => spool.schedule(step)

///|
extern "js" fn FilterSpool::publish(
  self : FilterSpool,
  next : () -> String,
  newline : Bool,
) -> Unit =
  #| (spool, next, newline) => spool.publish(next, newline)
