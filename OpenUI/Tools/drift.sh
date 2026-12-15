#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec python3 - "${1:?pass the pristine upstream checkout as an absolute path}" <<'PY'
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

pin = "59610d094a9075381c594b40d3d3753655df537e"
upstream = Path(sys.argv[1]).resolve()
if subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=upstream, text=True).strip() != pin:
    sys.exit(f"Expected upstream at {pin}")
paths = ["LICENSE", "packages/swift-lang", "packages/libraries/intelligent-ui-swift"]
if Path("Package.swift").exists():
    paths.extend(["Package.swift", "packages/Package.swift"])
intended = set()
for log in Path("Tools/intended").glob("*.txt"):
    for line in log.read_text().splitlines():
        if line and not line.startswith("#"):
            name, reason = line.split(maxsplit=1)
            intended.add(name)

typed = Path("packages/swift-lang/Sources/OpenUI/API/Typed")
for name, marker in [("Action", "// MARK: Typed handlers"), ("Tool", "extension View {")]:
    source = typed / f"Typed{name}s.swift"
    handler = typed / f"Typed{name}Handlers.swift"
    if not handler.exists() and marker in source.read_text():
        continue
    original = (upstream / source).read_bytes()
    cut = original.index(marker.encode())
    header = b"import SwiftUI\nimport OpenUI\n\n"
    if source.read_bytes() != original[:cut].rstrip() + b"\n" or handler.read_bytes() != header + original[cut:]:
        sys.exit(f"Cut at {marker} in {source} differs from upstream")

def files(root):
    return {str(p.relative_to(root)): p.read_bytes() for p in root.rglob("*") if p.is_file()}

with tempfile.TemporaryDirectory() as tmp:
    for side, root in [("a", upstream), ("b", Path.cwd())]:
        for path in paths:
            src, dst = root / path, Path(tmp, side, path)
            dst.parent.mkdir(parents=True, exist_ok=True)
            if src.is_dir():
                shutil.copytree(src, dst, ignore=shutil.ignore_patterns(".build", ".swiftpm", "Package.resolved", ".DS_Store"))
            elif src.exists():
                shutil.copy2(src, dst)
    before, after = (files(Path(tmp, side)) for side in ("a", "b"))
    changed = {p for p in before.keys() | after.keys() if before.get(p) != after.get(p)}
    local = {str(p) for p in Path("Tools").rglob("*") if p.is_file()} | {"UPSTREAM.md"}
    unknown = (changed | local) - intended
    if unknown:
        sys.exit("Missing change records:\n" + "\n".join(sorted(unknown)))
    diff = subprocess.run(["git", "diff", "--no-index", "--binary", "--no-prefix", "a", "b"],
                          cwd=tmp, stdout=subprocess.PIPE)
    if diff.returncode > 1:
        diff.check_returncode()
    Path("Tools/UPSTREAM.patch").write_bytes(diff.stdout)
    print(f"{len(changed)} upstream changes accounted for")
PY
