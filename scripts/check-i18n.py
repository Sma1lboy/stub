"""Fail if a Swift string key is missing from the catalog, a language is missing, or a catalog key is orphaned."""
import json, re, pathlib, sys
root = pathlib.Path(__file__).resolve().parent.parent
cat = json.loads((root / "Stub/Localizable.xcstrings").read_text())["strings"]
src = "\n".join(p.read_text() for directory in ("Stub", "Widget") for p in (root / directory).glob("*.swift"))
# Keys are dotted lowercase literals; interpolations become format specifiers in the catalog.
namespaces = {k.split(".")[0] for k in cat if "." in k}
used = set()
for m in re.finditer(r'"([a-z]+\.[a-z.]+)((?: \\\(.*?\))*)"', src):
    if m.group(1).split(".")[0] not in namespaces: continue  # SF Symbols, file names
    used.add(m.group(1) + "".join(" %" for _ in re.findall(r"\\\(", m.group(2))))
def norm(k): return re.sub(r"%[\d$]*(lld|@|d)", "%", k)
have = {norm(k): k for k in cat}
errors = [f"missing in catalog: {k}" for k in sorted(used) if k not in have]
errors += [f"orphan key: {have[k]}" for k in sorted(have) if k not in used and k != "Stub"]
for k, v in cat.items():
    for lang in ("zh-Hans", "en"):
        if not v.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value"):
            errors.append(f"{k}: no {lang}")
print("\n".join(errors) or f"i18n ok ({len(cat)} keys)")
sys.exit(1 if errors else 0)
