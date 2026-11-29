from pathlib import Path
import re

root = Path("/mnt/files/mj/MJ-Wallpaper-1.2.2-INTEGRATION")
builder = root / "Sources/Engine/TendiesBuilder.swift"
archive = root / "Sources/Engine/ZipArchive.swift"
report = Path("/mnt/files/mj/نتيجة/198-ENGINE-SAFETY-AUDIT.txt")

b = builder.read_text()
z = archive.read_text()
checks = []

def check(name, ok, detail=""):
    checks.append(("PASS" if ok else "FAIL", name, detail))

check("output existence guard",
      "fileExists(atPath: output.path)" in b and "output path already exists" in b)

check("unique sibling partial file",
      '.partial-" + UUID().uuidString + ".tendies"' in b)

check("partial cleanup defer",
      "defer { if !committed { try? FileManager.default.removeItem(at: partial) } }" in b)

check("writer failure catch",
      "catch {\n            out.abort()" in b)

check("writer abort closes handle",
      "if !closed { closed = true; try? handle.close() }" in z)

check("writer abort removes partial",
      "FileManager.default.removeItem(at: url)" in z)

check("finish checks closed state",
      "guard !closed else" in z)

check("finish handles write and close errors",
      "try handle.write(contentsOf: Data(central))" in z and
      "try handle.close()" in z and "catch {\n            abort()" in z)

check("entry write operations throw",
      all(x in z for x in [
          "func addRaw(", "func copy(", "func replace(", "func addStored("
      ]) and "try handle.write(contentsOf:" in z)

check("ZIP limits enforced",
      "maxU32" in z and "maxEntries" in z and
      "Archive exceeds the size supported without Zip64" in z)

check("cancellation before archive finish",
      "if isCancelled() { throw EngineError.cancelled }\n            try out.finish()" in b)

check("cancellation during frame writing",
      "for i in 0..<count {\n                if isCancelled()" in b)

check("partial archive validated",
      "ZipReader(url: partial)" in b and "z.testZip()" in b)

check("entry references validated",
      "missing.isEmpty" in b and "refs.count != count" in b)

check("cancellation after validation",
      "if isCancelled() { throw EngineError.cancelled }\n        // Success" in b)

check("final move only after validation",
      b.find("ZipReader(url: partial)") < b.find("moveItem(at: partial, to: output)"))

check("commit flag after successful move",
      "try FileManager.default.moveItem(at: partial, to: output); committed = true" in b)

check("frame extraction preserved",
      "private func extractFrames(" in b and
      "CGImageDestinationFinalize(d)" in b and
      "TendiesBuilder.frameH" in b)

check("working directory cleanup",
      "defer { try? FileManager.default.removeItem(at: work) }" in b)

check("no old unsafe output removal",
      "try? FileManager.default.removeItem(at: output)" not in b)

lines = ["MJ-Wallpaper 1.2.2 | ENGINE SAFETY AUDIT"]
for status, name, detail in checks:
    lines.append(f"{status} | {name}" + (f" | {detail}" if detail else ""))

failed = [x for x in checks if x[0] == "FAIL"]
lines.append(f"CHECKS: {len(checks)}")
lines.append(f"FAILURES: {len(failed)}")
lines.append("RESULT: " + ("PASS" if not failed else "REVIEW REQUIRED"))

report.parent.mkdir(parents=True, exist_ok=True)
report.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("PASS" if not failed else "REVIEW REQUIRED")
print("REPORT CREATED")
