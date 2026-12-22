#!/usr/bin/env python3
"""Build the bundled index of the EXFOR angular distributions (dσ/dΩ) in IAEA-NDS/exfortables_py.

Usage: build_angular_index.py <paths.txt> <commit> <YYYY-MM-DD> <out.deflate>

<paths.txt> is `git ls-tree -r --name-only HEAD` of exfortables_py at <commit> (see README.md). Only p, d, t, ³He
and α beams are kept, and no double-differential spectra (directories <channel>/energy/angle/). exfortables_py writes one file per incident energy, so the index groups the files of one
measurement (EXFOR subentry and pointer) and lists its energies:

    #exfortables_py-angle <commit> <date>
    @p/Al-27/p-el                                          directory before /angle/
    Al-27_p-el_Al-27|A.R.Ramos-D0078-002-2-2002|1.000e+06 1.050e+06      prefix|measurement|energies in eV

The file of an energy is <directory>/angle/<prefix>_E<energy>_<measurement>.txt. The energy "-" stands for a file
without energy in its name, <prefix>_<measurement>.txt; its single energy is in the file's header.
"""
import re
import sys
import zlib

NAME = re.compile(r"^(.+?)(?:_E([0-9.]+e[+-][0-9]+))?_([^_]+-[A-Z0-9]{5}-\d{3}-[^-]+-\d{4})\.txt$")


def main() -> None:
    paths, commit, date, out = sys.argv[1:5]
    groups: dict[str, dict[tuple[str, str], list[str]]] = {}
    kept = skipped = 0
    for line in open(paths, encoding="utf-8"):
        line = line.rstrip("\n").strip('"')
        if line.split("/", 1)[0] not in ("p", "d", "t", "h", "a") or "/angle/" not in line:
            continue
        directory, name = line.split("/angle/", 1)
        if directory.count("/") != 2:  # <channel>/energy/angle/ holds double-differential spectra
            continue
        m = NAME.match(name)
        if not m or "|" in name:
            skipped += 1
            if skipped <= 5:
                print("skipped:", line, file=sys.stderr)
            continue
        groups.setdefault(directory, {}).setdefault((m[1], m[3]), []).append(m[2] or "-")
        kept += 1
    text = [f"#exfortables_py-angle {commit} {date}"]
    for directory in sorted(groups):
        text.append("@" + directory)
        for (prefix, tail), energies in sorted(groups[directory].items()):
            text.append(f"{prefix}|{tail}|{' '.join(sorted(energies, key=lambda e: 0.0 if e == "-" else float(e)))}")
    raw = "\n".join(text).encode()
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    data = c.compress(raw) + c.flush()
    with open(out, "wb") as f:
        f.write(data)
    sets = sum(len(g) for g in groups.values())
    print(f"{kept} files, {sets} measurements, {len(groups)} channels, {skipped} skipped; {len(raw)} -> {len(data)} bytes")


if __name__ == "__main__":
    main()
