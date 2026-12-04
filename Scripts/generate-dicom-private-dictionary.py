#!/usr/bin/env python3
"""Generate DcmSwift's private data element dictionary.

Private Data Elements (PS3.5 7.8) have no official dictionary. This script
merges two community dictionaries, keyed by (Private Creator, group, low byte
of the element):

- pydicom's `_private_dict.py` (MIT), generated from GDCM's private
  dictionary (BSD-3-Clause);
- DCMTK's `private.dic` (BSD-3-Clause), for the entries GDCM does not have.

The source of each entry is kept: none of them is normative.
"""

from __future__ import annotations

import argparse
import ast
import json
import re
from pathlib import Path


PYDICOM_KEY = re.compile(r"^([0-9a-fA-F]{4})xx([0-9a-fA-F]{2})$")
DCMTK_KEY = re.compile(r'^\(([0-9a-fA-F]{4}),"([^"]+)",([0-9a-fA-F]{2})\)$')
VRS = {
    "AE", "AS", "AT", "CS", "DA", "DS", "DT", "FD", "FL", "IS", "LO", "LT", "OB", "OD", "OF", "OL", "OV", "OW",
    "PN", "SH", "SL", "SQ", "SS", "ST", "SV", "TM", "UC", "UI", "UL", "UN", "UR", "US", "UT", "UV",
}


def read_pydicom(path: Path) -> dict[str, dict[str, tuple[str, str, str]]]:
    """The dictionary literal of pydicom's module, read without running it."""
    module = ast.parse(path.read_text(encoding="utf-8"))
    for node in module.body:
        target = getattr(node, "target", None) or (getattr(node, "targets", None) or [None])[0]
        if getattr(target, "id", None) == "private_dictionaries":
            raw = ast.literal_eval(node.value)
            return {
                creator: {key: (vr, vm, name) for key, (vr, vm, name, _retired) in entries.items()}
                for creator, entries in raw.items()
            }
    raise RuntimeError("private_dictionaries was not found")


def read_dcmtk(path: Path) -> dict[str, dict[str, tuple[str, str, str]]]:
    creators: dict[str, dict[str, tuple[str, str, str]]] = {}
    for line in path.read_text(encoding="latin-1").splitlines():
        if not line.startswith("("):
            continue
        fields = line.split("\t")
        match = DCMTK_KEY.fullmatch(fields[0].strip())
        if not match or len(fields) < 4:
            continue  # ranges of groups and repeating elements are left out
        group, creator, low = match.groups()
        creators.setdefault(creator, {})[f"{group.lower()}xx{low.lower()}"] = (fields[1].strip(), fields[3].strip(), fields[2].strip())
    return creators


def generate(pydicom: Path, dcmtk: Path | None, pydicom_version: str, dcmtk_version: str) -> dict[str, object]:
    sources = [
        {"id": "gdcm", "name": f"GDCM private dictionary, through pydicom {pydicom_version}", "license": "BSD-3-Clause, MIT"},
        {"id": "dcmtk", "name": f"DCMTK {dcmtk_version} private.dic", "license": "BSD-3-Clause"},
    ]
    creators: dict[str, dict[str, dict[str, list[object]]]] = {}
    count = 0

    def add(creator: str, key: str, entry: tuple[str, str, str], source: int) -> None:
        nonlocal count
        match = PYDICOM_KEY.fullmatch(key)
        if not match:
            return
        group, low = match.group(1).lower(), match.group(2).lower()
        if int(group, 16) % 2 == 0:
            return
        vr, vm, name = entry
        vr = vr if vr in VRS else "UN"
        groups = creators.setdefault(creator.strip(), {})
        elements = groups.setdefault(group, {})
        if low in elements:
            return
        elements[low] = [vr, vm or "1", name.strip() or "Unknown", source]
        count += 1

    for creator, entries in read_pydicom(pydicom).items():
        for key, entry in entries.items():
            add(creator, key, entry, 0)
    if dcmtk is not None:
        for creator, entries in read_dcmtk(dcmtk).items():
            for key, entry in entries.items():
                add(creator, key, entry, 1)

    ordered = {
        creator: {group: dict(sorted(elements.items())) for group, elements in sorted(groups.items())}
        for creator, groups in sorted(creators.items())
    }
    return {"sources": sources, "entryCount": count, "creators": ordered}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pydicom", type=Path, required=True, help="pydicom's src/pydicom/_private_dict.py")
    parser.add_argument("--pydicom-version", required=True)
    parser.add_argument("--dcmtk", type=Path, help="DCMTK's share/dcmtk/private.dic")
    parser.add_argument("--dcmtk-version", default="")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    resource = generate(args.pydicom, args.dcmtk, args.pydicom_version, args.dcmtk_version)
    args.output.write_text(json.dumps(resource, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"{resource['entryCount']} entries, {len(resource['creators'])} creators")


if __name__ == "__main__":
    main()
