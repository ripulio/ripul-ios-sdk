#!/usr/bin/env python3
"""Refuses an app that has the developer tools in it (docs/dev-and-prod-builds.md).

    check_prod_build.py <App.app | App.ipa>...

The tools are parts of the SDK that a prod build doesn't link: `RipulDevTools`, and the site builder
it opens, `RipulSites`. Swift keeps the name of each part a program is made of, so a build that has
either says so, stripped or not. Exits 1 and says where, or 2 when what it was given is no app.
"""
from pathlib import Path
import sys
from zipfile import ZipFile, is_zipfile

# The parts' names as Swift writes them (length, then name), and what the site builder carries.
CODE = [b"13RipulDevTools", b"10RipulSites", b"RipulDevTools.", b"RipulSites."]
FILES = ["cms-block-catalogue.json", "RipulAgent_RipulSites.bundle", "RipulAgent_RipulDevTools.bundle"]


def files(app):
    """Each file of the app: its name inside it, and how to read it."""
    if app.is_dir():
        for path in sorted(app.rglob("*")):
            if path.is_file() and not path.is_symlink():
                yield path.relative_to(app).as_posix(), path.read_bytes
    else:
        archive = ZipFile(app)
        for item in archive.infolist():
            if not item.is_dir():
                yield item.filename, lambda item=item: archive.read(item)


def found(app):
    """What of the tools is in it, as (file, what)."""
    hits, names = [], set()
    for name, read in files(app):
        names.add(name)
        hits += [(name, part) for part in FILES if part in Path(name).parts]
        data = read()
        # Only programs: the SDK's own notes and pictures may say any word.
        if data[:4] in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xce\xfa\xed\xfe"):
            hits += [(name, part.decode()) for part in CODE if part in data]
    if not any(name.endswith("Info.plist") for name in names):
        raise ValueError(f"{app} is not an app")
    return hits


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    code = 0
    for path in map(Path, paths):
        try:
            if not path.is_dir() and not is_zipfile(path):
                raise ValueError(f"{path} is not an app")
            hits = found(path)
        except (OSError, ValueError) as problem:
            print(f"error: {problem}", file=sys.stderr)
            return 2
        if hits:
            code = 1
            print(f"error: {path.name} has the developer tools in it. The build people get must not link RipulDevTools or RipulSites.", file=sys.stderr)
            for name, part in hits[:12]:
                print(f"  {name}: {part}", file=sys.stderr)
        else:
            print(f"{path.name}: no developer tools in it.")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
