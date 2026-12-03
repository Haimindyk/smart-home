"""Copy the App Store screenshots out of exported UI-test attachments.

Usage: python3 -I scripts/collect-appstore-screenshots.py <exported-attachments-dir> <fastlane-screenshots-dir>
The UI test names them "appstore-<n>-<screen>"; each one is copied for every App Store language.
"""
import json
import pathlib
import re
import shutil
import sys

source, target = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
languages = ["he"]  # The listing is Hebrew only: the app is in Hebrew, and "K&H" is taken in English.


def attachments(node):
    if isinstance(node, dict):
        if "exportedFileName" in node:
            yield node
        for value in node.values():
            yield from attachments(value)
    elif isinstance(node, list):
        for value in node:
            yield from attachments(value)


found = {}
for item in attachments(json.loads((source / "manifest.json").read_text())):
    match = re.match(r"(appstore-\d+-[a-z]+)", item.get("suggestedHumanReadableName", ""))
    if match:
        found[match.group(1)] = source / item["exportedFileName"]

if len(found) < 3:
    sys.exit(f"Only {len(found)} App Store screenshots were found: {sorted(found)}")
for language in languages:
    folder = target / language
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    for name, path in sorted(found.items()):
        shutil.copy(path, folder / f"{name}.png")
print(f"{len(found)} screenshots: {', '.join(sorted(found))}")
