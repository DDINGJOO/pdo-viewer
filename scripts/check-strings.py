#!/usr/bin/env python3
"""Fails if a text shown by the app has no Korean translation, or a translation is unused."""
import pathlib, re, sys
root = pathlib.Path(__file__).resolve().parent.parent
source = "\n".join(p.read_text(encoding="utf-8") for p in (root / "Sources/PDOViewer").glob("*.swift"))
ko = set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', (root / "App/ko.lproj/Localizable.strings").read_text(encoding="utf-8"), re.M))
calls = r'(?:String\(localized: |Text\(|Label\(|Button\(|Toggle\(|Picker\(|\.help\(|accessibilityLabel\(|\bbutton\()"((?:[^"\\]|\\\([^)]*(?:\([^)]*\))*[^)]*\)|\\.)*)"'
def key(text):
    # String-valued interpolations become %@, everything else in this app is an Int.
    return re.sub(r'\\\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)',
                  lambda m: "%@" if re.search(r"partName|pageList|suggestedName|reason|^m$", m[1]) else "%lld", text)
used = {key(t) for t in re.findall(calls, source)}
missing, unused = sorted(used - ko), sorted(ko - used)
for t in missing: print("no Korean text:", t)
for t in unused: print("unused:", t)
sys.exit(bool(missing or unused))
