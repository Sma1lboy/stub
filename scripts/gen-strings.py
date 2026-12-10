"""Build Stub/Localizable.xcstrings from scripts/strings.tsv (key, zh-Hans, en). Chinese is the source of truth."""
import json, sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
strings = {}
for line in (root / "scripts/strings.tsv").read_text().splitlines():
    if not line.strip(): continue
    key, zh, en = line.split("\t")
    strings[key] = {"extractionState": "manual", "localizations": {
        lang: {"stringUnit": {"state": "translated", "value": v}} for lang, v in (("zh-Hans", zh), ("en", en))}}
(root / "Stub/Localizable.xcstrings").write_text(json.dumps({"sourceLanguage": "zh-Hans", "strings": strings, "version": "1.0"}, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
print(f"{len(strings)} keys")
