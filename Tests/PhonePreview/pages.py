#!/usr/bin/env python3
"""pages.py <folder> <folder> …, two by two: the pictures of the same name in each pair, and those that are not the same.

Every pixel is held to the other's own colour, so a shade that is off by a little is found. Exits 1 when any picture differs.
"""
import concurrent.futures
import pathlib
import struct
import subprocess
import sys
import tempfile


def pixels(picture):
    with tempfile.NamedTemporaryFile(suffix=".bmp") as kept:
        subprocess.run(["sips", "-s", "format", "bmp", picture, "--out", kept.name], capture_output=True, check=True)
        data = pathlib.Path(kept.name).read_bytes()
    start, (width, height, _, bits) = struct.unpack("<I", data[10:14])[0], struct.unpack("<iiHH", data[18:30])
    size, line = bits // 8, (width * bits // 8 + 3) // 4 * 4
    lines = [data[start + y * line: start + y * line + width * size] for y in range(abs(height))]
    return (lines[::-1] if height > 0 else lines), size


def differ(pair):
    """How many pixels, the most any colour in one is off by, and where they start and end."""
    (one, size), (other, _) = pixels(pair[0]), pixels(pair[1])
    if len(one) != len(other) or (one and len(one[0]) != len(other[0])):
        return -1, 255, "another size"
    count = most = 0
    rows, columns = [], []
    for y, (a, b) in enumerate(zip(one, other)):
        if a == b:
            continue
        for x in range(0, len(a), size):
            off = max(abs(a[x + k] - b[x + k]) for k in range(3))
            if off:
                count, most = count + 1, max(most, off)
                rows.append(y)
                columns.append(x // size)
    return count, most, f"{min(columns)},{min(rows)} to {max(columns)},{max(rows)}" if rows else ""


wrong = 0
for before, after in zip(map(pathlib.Path, sys.argv[1::2]), map(pathlib.Path, sys.argv[2::2])):
    one, other = {p.name for p in before.glob("*.png")}, {p.name for p in after.glob("*.png")}
    names = sorted(one & other)
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        found = list(pool.map(differ, [(before / n, after / n) for n in names]))
    bad = [(n, f) for n, f in zip(names, found) if f[0]]
    wrong += len(bad) + len(one ^ other)
    print(f"{before.name} and {after.name}: {len(names)} pictures, {len(names) - len(bad)} the same to the pixel, {len(bad)} not; in one only: {sorted(one ^ other)[:6]}")
    for name, (count, most, where) in bad:
        print(f"  {name}: {count} pixels, off by up to {most}, {where}")
sys.exit(1 if wrong else 0)
