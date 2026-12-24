#!/usr/bin/env python3
"""write.py <what measure.sh printed>: Sources/RipulAgent/PhonePreview/RipulPhoneModels.swift, from the simulators' own numbers.

What a simulator doesn't say is here: what sits in the screen's top (`cutout`), and what each is listed under."""
import re
import sys
from pathlib import Path

ORDER = ["Duo", "18", "17", "16", "15", "14", "13", "12", "SE"]
FAMILY = {"iPhone-Air": "17", "iPhone-SE-3rd-generation": "SE", "iPhone-Duo": "Duo"}
ISLAND = {"iPhone-14-Pro", "iPhone-14-Pro-Max"}
NONE = {"iPhone-SE-3rd-generation", "iPhone-Duo"}
LINE = re.compile(r"^(iPhone\S+) (\S+) (closed|open): .*?MODEL (\w+) size ([\d.]+)x([\d.]+) safe ([\d.,]+) corner ([\d.]+) classes (\w+)/(\w+)")

seen = {}
for line in Path(sys.argv[1]).read_text(errors="replace").splitlines():
    m = LINE.match(line)
    if not m:
        continue
    kind, _, pose, hold, w, h, safe, corner, across, down = m.groups()
    seen.setdefault((kind, pose), {})["upright" if hold == "portrait" else "turned"] = (
        float(w), float(h), [float(x) for x in safe.split(",")], float(corner), across == "regular", down == "compact")


def classes(v):
    return f".init(isWide: {str(v[4]).lower()}, isShort: {str(v[5]).lower()})"


def insets(v):
    return ".init(" + ", ".join(f"{x:g}" for x in v[2]) + ")"


# iOS lets no app turn an open Duo, so both readings are of it as it unfolds, on its side. Upright is as it was read off a
# simulator turned by hand (Tests/Thermal/DuoComposerTurnTests.swift in the app; memory: project_duo_top_chrome_camera_band).
opened = seen.get(("iPhone-Duo", "open"))
if opened and all(v[:2] == (951, 669) for v in opened.values()):
    opened["upright"] = (669, 951, [82, 0, 34, 0], opened["turned"][3], True, False)
if seen.get(("iPhone-Duo", "open")) == seen.get(("iPhone-Duo", "closed")):
    sys.exit("the Duo was not open when it was measured open")
rows = []
for (kind, pose), at in seen.items():
    if set(at) != {"upright", "turned"}:
        sys.exit(f"{kind} {pose}: measured only {sorted(at)}")
    up, side = at["upright"], at["turned"]
    if up[0] > up[1] or side[:2] != (up[1], up[0]):
        sys.exit(f"{kind} {pose}: upright {up[:2]}, on its side {side[:2]}")
    family = FAMILY.get(kind) or re.match(r"iPhone-(\d+)", kind).group(1)
    duo = family == "Duo"
    name = "iPhone SE" if family == "SE" else kind.replace("-", " ") + (f", {pose}" if duo else "")
    ident = "iphone-se" if family == "SE" else kind.lower() + (f"-{pose}" if duo else "")
    notched = (family in ("12", "13", "14") and kind not in ISLAND) or kind.endswith("e")
    cutout = "none" if kind in NONE else "notch" if notched else "island"
    rows.append((ORDER.index(family), up[0], up[1], name,
                 f'        .init(id: "{ident}", name: "{name}", family: "iPhone {family}", width: {up[0]:g}, height: {up[1]:g}, upright: {insets(up)}, turned: {insets(side)},\n'
                 f'              corner: {up[3]:g}, cutout: .{cutout}, uprightClasses: {classes(up)}, turnedClasses: {classes(side)}),'))
rows.sort(key=lambda r: r[:4])

out = Path(__file__).resolve().parents[2] / "Sources/RipulAgent/PhonePreview/RipulPhoneModels.swift"
out.write_text(
    "import CoreGraphics\n\n"
    "// Written by tools/phone-models/write.py from each model's own simulator. Don't change a number here: measure again.\n"
    "extension RipulPhone {\n"
    "    /// The Duo, shut and open, then every iPhone from the 12 up, the newest year first and narrow to wide within it.\n"
    "    public static let all: [RipulPhone] = [\n" + "\n".join(r[4] for r in rows) + "\n    ]\n}\n")
print(len(rows), "phones")
