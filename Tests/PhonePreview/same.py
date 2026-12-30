#!/usr/bin/env python3
"""same.py <picture> <picture> …, two by two: how much of each pair is different, the clock apart.

A pixel is different when a colour in it is off by more than a tenth. Exits 1 when any pair is by more than 0.05%.
"""
import pathlib
import struct
import subprocess
import sys

CLOCK = 180  # an iPhone's status bar, in pixels


def rows(picture):
    kept = pathlib.Path(picture).with_suffix(".bmp")
    subprocess.run(["sips", "-s", "format", "bmp", picture, "--out", kept], capture_output=True, check=True)
    data = kept.read_bytes()
    kept.unlink()
    start, (width, height, _, bits) = struct.unpack("<I", data[10:14])[0], struct.unpack("<iiHH", data[18:30])
    size, line = bits // 8, (width * bits // 8 + 3) // 4 * 4
    lines = [data[start + y * line: start + y * line + width * size] for y in range(abs(height))]
    return (lines[::-1] if height > 0 else lines)[CLOCK:], size


worst = 0
for a, b in zip(sys.argv[1::2], sys.argv[2::2]):
    (one, size), (other, _) = rows(a), rows(b)
    seen = wrong = 0
    for left, right in list(zip(one, other))[::2]:
        seen += len(left) // size // 2
        if left != right:
            wrong += sum(any(abs(left[x + k] - right[x + k]) > 24 for k in range(3)) for x in range(0, len(left) - 3, size * 2))
    share = 100 * wrong / seen
    worst = max(worst, share)
    print(f"{pathlib.Path(a).stem} and {pathlib.Path(b).stem}: {share:.3f}% different")
sys.exit(1 if worst > 0.05 else 0)
