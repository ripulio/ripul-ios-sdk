#!/usr/bin/env python3
"""compare.py <the iPhone's record> <the Mac's logs…>: does each popover open where the iPhone put it?

One line a popover: the button (x y w h), the popover's size, whether it asked to stay a popover, then
the arrow's side and the panel's frame. Within a point counts as the same place. Exits 1 on a difference
other than the one known: the popover left to the system's choice, a sheet on a phone, sits 10 points lower.
"""
import collections
import re
import sys

LINE = re.compile(r"(\d+) (\d+) (\d+) (\d+) (\d+) (\d+) (\d) (\w+) dir (\d+) content ([-\d.inf]+) ([-\d.inf]+) ([-\d.inf]+) ([-\d.inf]+)")


def places(path):
    out = {}
    for line in open(path).read().replace("\r", "").split("\n"):
        found = LINE.match(line)
        if found:
            out[tuple(map(int, found.groups()[:7]))] = (int(found[9]), *map(float, found.groups()[9:13]))
    return out


iphone, mac = places(sys.argv[1]), {}
for path in sys.argv[2:]:
    mac.update(places(path))

same, wrong, by = 0, [], collections.Counter()
for case, (side, *frame) in iphone.items():
    if case not in mac:
        wrong.append(f"  {case}: not tried")
        continue
    mac_side, *mac_frame = mac[case]
    off = tuple(round(b - a, 1) for a, b in zip(frame, mac_frame))
    if mac_side == side and max(map(abs, off)) <= 1:
        same += 1
    elif case[6] == 0 and off == (0.0, 10.0, 0.0, -10.0):
        by["the sheet, 10 points lower (known)"] += 1
    else:
        wrong.append(f"  {case}: the iPhone {side} {frame}, the Mac {mac_side} {mac_frame}")

print(f"{same} of {len(iphone)} open where the iPhone puts them" + "".join(f"; {n} {what}" for what, n in by.items()))
print("\n".join(wrong[:20]))
sys.exit(1 if wrong else 0)
