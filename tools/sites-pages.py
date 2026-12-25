#!/usr/bin/env python3
"""Sites' own pages, copied from Ripul's CMS site into the package.

    python3 ripul-ios-sdk/tools/sites-pages.py           write the copy
    python3 ripul-ios-sdk/tools/sites-pages.py --check   say whether it is behind

They are pages of Ripul's own site (`ripul-app`), and are changed there. Ripul's apps read them from the site. An app of
somebody else's that has the editor in it has no key to that site, and draws this copy. Run
`ripul-native-app/scripts/refresh-ripul-app-snapshot.sh` first: this reads what that wrote.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SNAPSHOT = ROOT / "shared" / "ripul-app-snapshot.json"
COPY = ROOT / "ripul-ios-sdk" / "Sources" / "RipulSites" / "Resources" / "sites-pages.json"
SLUGS = ["sites", "site_pages", "site_versions", "site_publish", "site_add_block"]

pages = {page["slug"]: page for page in json.loads(SNAPSHOT.read_text())["cms"]["pages"]}
missing = [slug for slug in SLUGS if slug not in pages]
if missing:
    sys.exit(f"not on Ripul's site, or not in {SNAPSHOT.name} yet: {', '.join(missing)}")
copy = json.dumps({"pages": [pages[slug] for slug in SLUGS]}, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
if "--check" in sys.argv:
    if COPY.read_text() != copy:
        sys.exit(f"{COPY.name} is behind Ripul's site: run python3 {Path(__file__).relative_to(ROOT)}")
    print("the package has Sites' pages as they are on Ripul's site")
else:
    COPY.write_text(copy)
    print({slug: len(json.dumps(pages[slug])) for slug in SLUGS})
