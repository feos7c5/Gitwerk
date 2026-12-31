#!/usr/bin/env python3
"""Compares the texts the compiler found with the String Catalog.

usage: check.py CATALOG REPORT.json BUILD_FOLDER...
Prints texts without a translation and texts nobody uses any more.
"""
import json
import pathlib
import sys

catalog_path, report_path, *folders = sys.argv[1:]
catalog = json.load(open(catalog_path, encoding="utf-8"))["strings"]

used = {}
for folder in folders:
    for file in pathlib.Path(folder).rglob("*.stringsdata"):
        if not any(target in str(file) for target in ("Kodri.build", "KodriWidget.build", "KodriFiles.build")):
            continue
        try:
            data = json.load(open(file, encoding="utf-8"))
        except ValueError:
            continue
        for entry in data.get("tables", {}).get("Localizable", []):
            used.setdefault(entry["key"], pathlib.Path(data.get("source", file.name)).name)

languages = sorted({language for entry in catalog.values() for language in entry.get("localizations", {})})
missing = {key: source for key, source in used.items() if key.strip() and key not in catalog}
unused = sorted(key for key in catalog if key not in used)
incomplete = sorted(key for key, entry in catalog.items() if set(entry.get("localizations", {})) != set(languages))

json.dump({"used": used, "missing": missing, "unused": unused, "incomplete": incomplete},
          open(report_path, "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
print(f"{len(used)} texts, languages: {', '.join(languages)}, "
      f"missing: {len(missing)}, incomplete: {len(incomplete)}, unused: {len(unused)}")
for key, source in sorted(missing.items())[:40]:
    print(f"- {source}: {key!r}")
