#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec python3 - <<'PY'
from pathlib import Path
import json
import re
import subprocess
import sys

base = Path.cwd()
kit = base.parent
has_kit = (kit / "Sources/DynamicWidgetKit").is_dir()

def targets(package):
    data = json.loads(subprocess.check_output(["swift", "package", "dump-package"], cwd=package))
    result = {}
    for target in data["targets"]:
        name = target["name"]
        folder = "Tests" if target["type"] == "test" else "Sources"
        target["path"] = package / (target.get("path") or f"{folder}/{name}")
        result[name] = target
    return result

def dependencies(target):
    return {next(iter(d.values()))[0] for d in target["dependencies"]}

def require(condition, error):
    if not condition:
        sys.exit(error)

def ownership(graph, production_only=False):
    for tree in ["swift-lang", "libraries/intelligent-ui-swift"]:
        for folder in (["Sources"] if production_only else ["Sources", "Tests"]):
            for source in (base / "packages" / tree / folder).rglob("*.swift"):
                if source.name == "RootManifestTests.swift":
                    continue
                owners = []
                for name, target in graph.items():
                    root = target["path"]
                    if root not in source.parents:
                        continue
                    path = source.relative_to(root).as_posix()
                    if path in target["exclude"]:
                        continue
                    if target.get("sources") is None or path in target["sources"]:
                        owners.append(name)
                require(len(owners) == 1, f"{source} owned by {owners}")

shared = targets(base)
app = targets(base / "packages")
graph = {**shared, **app}
ownership(graph)
for name, target in app.items():
    if target["type"] == "test":
        continue
    files = set(target["sources"])
    require(files == set(shared[name[:-3]]["exclude"]), f"{name} sources differ from shared exclusions")
    for file in files:
        require((target["path"] / file).is_file(), f"Missing {file}")

if has_kit:
    root = targets(kit)
    ownership(root, production_only=True)
    for name, target in graph.items():
        if target["type"] == "test":
            continue
        for key in ["type", "path", "exclude", "sources", "resources", "settings"]:
            require(root[name].get(key) == target.get(key), f"{name} differs in {key}")
        require(dependencies(root[name]) == dependencies(target), f"{name} dependencies differ")
    for name, target in root.items():
        if name.startswith("DynamicWidget"):
            require(not dependencies(target).intersection(app), f"{name} links an app target")
    for source in (kit / "Sources").rglob("*.swift"):
        require(not re.search(r"\bimport\s+OpenUI(IntelligentUI)?App\b", source.read_text()), f"App import in {source}")

inputs = shared["OpenUIIntelligentUI"]["path"] / "Inputs"
for file in inputs.glob("*.swift"):
    if "Inputs/" + file.name not in shared["OpenUIIntelligentUI"]["exclude"]:
        require(not re.search(r"\bButton\s*(?:\{|\\?\(\s*action:)", file.read_text()), f"Local button in {file}")

spi = []
for target in shared.values():
    if target["type"] != "regular":
        continue
    for file in target["path"].rglob("*.swift"):
        for line in file.read_text().splitlines():
            if "@_spi(" in line and "import " not in line:
                spi.append(f"{file.relative_to(base)}: {line.strip()}\n")
require("".join(sorted(spi)) == Path("Tools/spi-list.txt").read_text(), "Review changes to SPI declarations")
print("Manifest, source ownership, import, press and SPI checks passed")
PY
