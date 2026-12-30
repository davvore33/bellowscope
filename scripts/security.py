#!/usr/bin/env python3
"""Controlli di sicurezza statici su sorgenti, sito e storia del repository.

    scripts/security.py

I test sugli ingressi ostili sono in Tests/SecurityTests.swift (girano con scripts/coverage.py).
"""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = {p: p.read_text() for p in sorted((ROOT / "Sources").rglob("*.swift"))}
failures = []


def check(name, found):
    print(f"{'OK  ' if not found else 'NO  '} {name}")
    for item in found:
        print(f"       {item}")
    failures.extend(found)


def in_sources(pattern):
    return [f"{path.name}:{number}: {line.strip()[:120]}"
            for path, text in SOURCES.items()
            for number, line in enumerate(text.splitlines(), 1)
            if not line.strip().startswith("//") and re.search(pattern, line)]


check("Nessuna connessione di rete nell'app",
      in_sources(r"URLSession|NWConnection|NWListener|WKWebView|CFSocket|import Network\b"))
check("Nessun indirizzo http non cifrato", in_sources(r"\"http://"))
check("Nessun try! (un errore non deve chiudere l'app)", in_sources(r"\btry!"))
check("Niente print o NSLog con dati dell'utente", in_sources(r"(?<![\w.])(print|NSLog|debugPrint)\("))
check("Coordinate GPS mai nel registro", in_sources(r"EventLog.*(coordinate|latitude|longitude)"))
check("Nessuna libreria di terze parti",
      [line for line in (ROOT / "project.yml").read_text().splitlines()
       if re.match(r"\s*(packages:|- (package|framework|carthage):)", line)])

manifest = (ROOT / "Sources/PrivacyInfo.xcprivacy").read_text()
required = {
    "UserDefaults": r"UserDefaults|@AppStorage",
    "DiskSpace": r"volumeAvailableCapacity|systemFreeSize|statfs",
    "SystemBootTime": r"systemUptime|mach_absolute_time",
    "FileTimestamp": r"creationDateKey|contentModificationDateKey|\.modificationDate|getattrlist|\bfstat\(",
}
check("API con motivo obbligatorio dichiarate nel manifest privacy",
      [f"{name}: usata e non dichiarata" for name, pattern in required.items()
       if in_sources(pattern) and f"NSPrivacyAccessedAPICategory{name}" not in manifest])

check("Il sito non carica nulla da terzi",
      [f"{p.name}: {m[0]}" for p in (ROOT / "docs").glob("*.html")
       for m in re.finditer(r"<(script|img|iframe|source)[^>]*\ssrc=\"(https?:)?//[^\"]*\"|<link[^>]*rel=\"stylesheet\"[^>]*href=\"(https?:)?//[^\"]*\"",
                            p.read_text())])

history = subprocess.run(["git", "log", "--all", "-p", "--no-color"], cwd=ROOT,
                         capture_output=True, text=True, errors="replace").stdout
secrets = {
    "chiave privata": r"BEGIN [A-Z ]*PRIVATE KEY",
    "token GitHub": r"gh[pousr]_[A-Za-z0-9]{30}",
    "chiave AWS": r"AKIA[0-9A-Z]{16}",
    "chiave API": r"\bsk-[A-Za-z0-9_-]{30}",
    "identificativo di un dispositivo": r"\b0000\d{4}-[0-9A-F]{16}\b",
    "percorso personale": r"/Users/(?!\*)[a-z]+/",
    "email personale": r"[\w.+-]+@(gmail|icloud|outlook|hotmail|yahoo)\.com",
}
check("Nessun segreto o dato personale nella storia del repository",
      [f"{name} presente" for name, pattern in secrets.items() if re.search(pattern, history)])
tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True).stdout.splitlines()
check("Nessun file di firma o credenziali nel repository",
      [f for f in tracked if re.search(r"\.(p8|p12|pem|key|cer|mobileprovision|env)$", f)])

sys.exit(1 if failures else 0)
