"""Adds your private bits (Google keys and your icon) to a betse.ipa built by GitHub.

This happens on your own PC so they never go into the public project.
Usage:  python finish-app.py betse.ipa
"""
import json
import pathlib
import sys
import zipfile

HOME = pathlib.Path.home()
src = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "betse.ipa")
out = src.with_name("betse-ready.ipa")
extra = {}

keys = HOME / ".betse" / "google.json"
if keys.exists():
    d = json.loads(keys.read_text("utf-8"))
    if d.get("id") and d.get("secret"):
        extra["google-keys.json"] = json.dumps({"id": d["id"], "secret": d["secret"]})  # never the sign-in itself
logo = HOME / ".betse" / "logo.png"
if logo.exists():
    extra["logo.png"] = logo.read_bytes()

with zipfile.ZipFile(src) as a, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as b:
    app = next(n for n in a.namelist() if n.endswith(".app/"))
    for i in a.infolist():
        if i.filename not in {app + n for n in extra}:
            b.writestr(i, a.read(i))
    for name, data in extra.items():
        b.writestr(app + name, data)

print("Google keys:", "added" if "google-keys.json" in extra else "not found, so sign-in will be off")
print("Your icon:  ", "added" if "logo.png" in extra else "not found, using the plain one")
print("Install this file:", out.resolve())
