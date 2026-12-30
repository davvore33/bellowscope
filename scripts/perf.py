#!/usr/bin/env python3
"""Tempo, cicli e istruzioni per funzione (Tests/PerformanceTests.swift), in build Release.

    scripts/perf.py            misura e confronta le istruzioni con la base
    scripts/perf.py --update   misura e salva la nuova base

Fallisce se una funzione esegue oltre il 25% di istruzioni in più della base (e almeno 500 in più,
sotto quella soglia è rumore). Tempo e cicli si mostrano ma non fanno fallire: cambiano con il
carico del Mac.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASELINE = ROOT / "design/performance-baseline.json"
REPORT = ROOT / "design/performance.md"


def measure():
    run = subprocess.run(
        ["xcodebuild", "test", "-project", "Rangefinder.xcodeproj", "-scheme", "Rangefinder",
         "-destination", "platform=iOS Simulator,name=iPhone 18 Pro", "-configuration", "Release",
         "-only-testing:RangefinderTests/PerformanceTests", "ENABLE_TESTABILITY=YES"],
        cwd=ROOT, capture_output=True, text=True)
    results = {m[1]: (float(m[2]), float(m[3]), float(m[4]))
               for m in re.finditer(r"^PERF (\S+) ([\d.]+) (\d+) (\d+)$", run.stdout, re.M)}
    if run.returncode or not results:
        print("\n".join(l for l in run.stdout.splitlines() if "error:" in l or "TEST " in l) or run.stderr[-2000:])
        sys.exit(1)
    return results


def functions():
    """(Tipo, funzione) di tutti i sorgenti."""
    found = set()
    for path in (ROOT / "Sources").glob("*.swift"):
        owner = None
        for line in path.read_text().splitlines():
            type_ = re.match(r"\s*(?:\w+ )*(?:class|struct|enum|extension) ([A-Z]\w*)", line)
            if type_:
                owner = type_[1]
            func = re.search(r"\bfunc (\w+)", line)
            if func and owner:
                found.add((owner, func[1]))
    return found


def duration(ns):
    if ns >= 1e6:
        return f"{ns / 1e6:.2f} ms"
    if ns >= 1e3:
        return f"{ns / 1e3:.1f} µs"
    return f"{ns:.0f} ns"


def main():
    results = measure()
    baseline = json.loads(BASELINE.read_text()) if BASELINE.exists() else {}
    worse = []
    rows = ["| Funzione | Tempo | Cicli | Istruzioni |", "|---|--:|--:|--:|"]
    for name, (ns, cycles, instructions) in sorted(results.items(), key=lambda item: -item[1][0]):
        rows.append(f"| {name} | {duration(ns)} | {cycles:,.0f} | {instructions:,.0f} |")
        base = baseline.get(name)
        if base and instructions > base * 1.25 and instructions - base > 500:
            worse.append(f"{name}: {base:,.0f} → {instructions:,.0f} istruzioni")
    measured = {tuple(name.split("/")[0].split(".")[:2]) for name in results}
    missing = sorted(f"{t}.{f}" for t, f in functions() - measured)
    total = len(functions())
    text = ("# Prestazioni per funzione\n\nGenerato da `scripts/perf.py --update`. Build Release nel "
            "simulatore: cicli e tempi sono del Mac, non dell'iPhone.\n\n**Misure su iPhone:** ancora da fare "
            "(Impostazioni → Sperimentale → Misura le prestazioni).\n\n" + "\n".join(rows)
            + f"\n\n## Non misurate ({len(missing)} di {total} nomi di funzione)\n\nPilotano la "
            "fotocamera, disegnano l'interfaccia, o sono private.\n\n" + ", ".join(missing) + "\n")
    print("\n".join(rows))
    print(f"\nMisurate: {len(results)} voci. Funzioni non misurate: {len(missing)} di {total}.")
    if "--update" in sys.argv:
        BASELINE.write_text(json.dumps({n: round(r[2]) for n, r in sorted(results.items())}, indent=2) + "\n")
        REPORT.write_text(text)
    elif not baseline:
        print("Nessuna base: esegui --update.")
        sys.exit(1)
    elif worse:
        print("\nPEGGIORATE:\n  " + "\n  ".join(worse))
        sys.exit(1)


main()
