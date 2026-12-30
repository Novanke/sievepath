// Parse a complete moonc -v line. Ignore unrelated diagnostics, but fail
// closed on conflicting versions, failed processes and invalid compiler output.
const versionLine = /^(?:moonc(?:\s+version:?)?\s+)?v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*))?(?:\+[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?(?:\s+\([^()]+\))?$/;

export function supported({status, stdout, stderr}) {
  if (status !== 0) return false;
  const versions = new Set();
  for (const raw of [stdout, stderr].join("\n").split(/\r?\n/)) {
    const line = raw.trim();
    const parsed = versionLine.exec(line);
    if (!parsed) {
      if (/^(?:moonc(?:\s+version:?)?\s+)?v?\d+\./.test(line)) return false;
      continue;
    }
    const [, major, minor, patch, pre] = parsed;
    if (major === "0" || pre?.split(".").some(id => /^0\d+$/.test(id))) return false;
    if (major === "1" && minor === "0" && patch === "0" && pre) {
      const rc = /^rc[.-]?([1-9]\d*)(?:[.-].+)?$/.exec(pre);
      if (!rc || Number(rc[1]) < 3) return false;
    }
    versions.add([major, minor, patch, pre].join(":"));
  }
  return versions.size === 1;
}
