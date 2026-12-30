import { spawnSync } from "node:child_process";
import { supported } from "./compiler.mjs";

const result = spawnSync("moonc", ["-v"], { encoding: "utf8" });
if (result.error) throw result.error;
console.log([result.stdout, result.stderr].join("\n").trim());
if (!supported(result)) {
  console.error("SievePath requires moonc >= 1.0.0-rc3");
  process.exitCode = 1;
}
