"""Give the xcresult attachments their human names.

`xcresulttool export attachments` writes UUID file names and leaves the readable name in
`manifest.json`; a release full of UUIDs is unreadable, so rename in place. Missing pieces are
skipped: the lane must publish whatever it managed to shoot, not fail on a shape change.
"""
import json
import os
import re
import sys


def main(out):
    path = os.path.join(out, "manifest.json")
    try:
        with open(path, encoding="utf-8") as f:
            manifest = json.load(f)
    except Exception as e:                      # no manifest, nothing to rename
        print(f"shots: no manifest ({e})")
        return
    for suite in manifest if isinstance(manifest, list) else [manifest]:
        for a in suite.get("attachments", []):
            src = os.path.join(out, a.get("exportedFileName", ""))
            name = a.get("suggestedHumanReadableName") or ""
            if not name or not os.path.isfile(src):
                continue
            safe = re.sub(r"[^A-Za-z0-9._ -]+", "", name).strip().replace(" ", "-")
            if not safe or safe == a["exportedFileName"]:
                continue
            try:
                os.replace(src, os.path.join(out, safe))
            except OSError as e:
                print(f"shots: kept {a['exportedFileName']} ({e})")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out")
