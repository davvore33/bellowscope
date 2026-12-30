#!/usr/bin/env python3
"""Code coverage e feature coverage.

    scripts/coverage.py            esegue i test e confronta con la soglia
    scripts/coverage.py --update   accetta i valori attuali come nuova soglia
    scripts/coverage.py --features controlla solo la matrice delle funzioni (senza compilare)
"""
import json
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASELINE = ROOT / "design/coverage-baseline.json"
FEATURES = ROOT / "design/features.md"
SIMULATOR = "platform=iOS Simulator,name=iPhone 18 Pro"
# Quanto può oscillare una misura prima di contare come calo, in punti.
SLACK = 2.0


def check_features():
    tests = set()
    for path in (ROOT / "Tests").glob("*.swift"):
        tests.update(re.findall(r"func (test\w+)\(", path.read_text()))

    total = automated = phone_only = nothing = 0
    missing = []
    for line in FEATURES.read_text().splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) != 3 or cells[0] in ("Funzione", "") or set(cells[0]) <= {"-", ":"}:
            continue
        name, named, phone = cells
        referenced = re.findall(r"`(test\w+)`", named)
        missing += [f"{name}: {test}" for test in referenced if test not in tests]
        total += 1
        if referenced:
            automated += 1
        elif phone.startswith("✓"):
            phone_only += 1
        else:
            nothing += 1

    print(f"Funzioni: {total}")
    print(f"  con almeno un test automatico: {automated} ({100 * automated / total:.0f}%)")
    print(f"  verificate solo sul telefono:  {phone_only}")
    print(f"  mai verificate:                {nothing}")
    if missing:
        print("Test citati nella matrice che non esistono:", *missing, sep="\n  ")
    return not missing


def measure():
    with tempfile.TemporaryDirectory() as folder:
        bundle = f"{folder}/cov.xcresult"
        build = subprocess.run(
            ["xcodebuild", "test", "-project", "Rangefinder.xcodeproj", "-scheme", "Rangefinder",
             "-destination", SIMULATOR, "-enableCodeCoverage", "YES", "-resultBundlePath", bundle],
            cwd=ROOT, capture_output=True, text=True)
        if build.returncode:
            print(*[l for l in build.stdout.splitlines() if "error:" in l][:20], sep="\n")
            sys.exit("Test falliti: coverage non misurata.")
        report = json.loads(subprocess.check_output(["xcrun", "xccov", "view", "--report", "--json", bundle]))
    app = next(t for t in report["targets"] if t["name"].endswith(".app"))
    files = {f["name"]: round(100 * f["lineCoverage"], 1) for f in app["files"]}
    return {"total": round(100 * app["lineCoverage"], 1), "files": dict(sorted(files.items()))}


def main():
    features_ok = check_features()
    if "--features" in sys.argv:
        sys.exit(0 if features_ok else 1)

    current = measure()
    print(f"\nRighe coperte: {current['total']}%")
    for name, value in sorted(current["files"].items(), key=lambda item: item[1]):
        print(f"  {value:5.1f}%  {name}")

    if "--update" in sys.argv:
        BASELINE.write_text(json.dumps(current, indent=2) + "\n")
        print(f"\nSoglia aggiornata in {BASELINE.relative_to(ROOT)}")
        sys.exit(0 if features_ok else 1)

    baseline = json.loads(BASELINE.read_text())
    drops = [("totale", baseline["total"], current["total"])]
    drops += [(n, baseline["files"][n], v) for n, v in current["files"].items() if n in baseline["files"]]
    drops = [(n, old, new) for n, old, new in drops if new < old - SLACK]
    for name, old, new in drops:
        print(f"CALO {name}: {old}% → {new}%")
    sys.exit(0 if features_ok and not drops else 1)


if __name__ == "__main__":
    main()
