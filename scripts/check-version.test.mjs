import assert from "node:assert/strict";
import test from "node:test";
import { supported } from "./compiler.mjs";

for (const [text, expected] of [
  ["v0.10.14", false],
  ["1.0.0-beta5", false],
  ["v1.0.0-rc1+3c0520448 (2026-11-26)", false],
  ["moonc v1.0.0-rc2", false],
  ["1.0.0-rc.2", false],
  ["1.0.0-rc2.9", false],
  ["v1.0.0-rc3+59b6157b9 (2026-12-22)", true],
  ["1.0.0-rc.3", true],
  ["moonc version: 1.0.0-rc4", true],
  ["1.0.0-rc10", true],
  ["1.0.0", true],
  ["1.0.1", true],
  ["1.2.0", true],
  ["2.0.0", true],
  ["1.0.0-rc03", false],
  ["1.0.0-rc3dirty", false],
  ["1.0.0-rc3+", false],
  ["warning: requires 1.0.0-rc3", false],
  ["moonc v1.0.0-rc3+\n1.0.0", false],
  ["", false],
]) {
  test(JSON.stringify(text), () => {
    assert.equal(supported({status: 0, stdout: text, stderr: ""}), expected);
  });
}

test("check stderr, reject conflicting output and nonzero exit", () => {
  const result = {status: 0, stdout: "warning: cache unavailable", stderr: "v1.0.0-rc3"};
  assert.ok(supported(result));
  assert.ok(!supported({...result, stdout: "v1.0.0"}));
  assert.ok(!supported({...result, status: 1}));
});
