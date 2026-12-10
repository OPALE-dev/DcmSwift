"""Compare the partial read of malformed DICOM files by DcmSwift and pydicom.

  pydicom_partial.py [--resynchronize] DCMPRINT PATH...

DCMPRINT is the DcmPrint executable. Each file is read by
`DcmPrint --tolerant -f JSON` and by `pydicom.dcmread(force=True)`, whose
iteration stops at the first unreadable element. The top-level data set
tags DcmSwift keeps must be a prefix of those pydicom reads: DcmSwift drops
the element it cannot read, where pydicom may keep it with a truncated or
undecoded value. A file pydicom cannot read at all is reported, not counted
as a difference. Exits 1 on any difference.

With --resynchronize, each file is read by `DcmPrint --resynchronize`, which
resumes reading after an unreadable element, and compared with the raw
elements pydicom holds before converting their values (`Dataset.keys()`):
pydicom reads past an unknown VR, not past a length beyond the file. Every
tag DcmSwift keeps, up to the last dictionary or private tag pydicom read,
must be one pydicom read; the tags DcmSwift reads beyond it are counted and
shown, as pydicom has no opinion on them.
"""
import json, subprocess, sys, warnings
import pydicom

warnings.simplefilter("ignore")
arguments = [a for a in sys.argv[1:] if a != "--resynchronize"]
resynchronize = "--resynchronize" in sys.argv[1:]
dcmprint, paths = arguments[0], arguments[1:]
differences = 0
for path in paths:
    mode = "--resynchronize" if resynchronize else "--tolerant"
    run = subprocess.run([dcmprint, mode, "-f", "JSON", path], capture_output=True, text=True)
    if run.returncode == 1:
        ours = None
    else:
        ours = sorted(json.loads(run.stdout or "{}").keys())
    failure = "; ".join(l.removeprefix(path + ": ") for l in run.stderr.splitlines() if l.startswith(path + ": "))

    theirs = []
    if resynchronize:
        try:
            dataset = pydicom.dcmread(path, force=True)
        except Exception as error:
            print(f"{path}: pydicom cannot read it ({type(error).__name__}); DcmSwift keeps {len(ours or [])} element(s); {failure}")
            continue
        raw = [f"{tag.group:04X}{tag.element:04X}" for tag in sorted(dataset.keys())]
        known = [t for t in raw if int(t[:4], 16) % 2 == 1 or pydicom.datadict.dictionary_has_tag(int(t, 16))]
        last = known[-1] if known else ""
        within = [t for t in (ours or []) if t <= last]
        beyond = [t for t in (ours or []) if t > last]
        unknown = [t for t in within if t not in raw]
        if ours is None:
            print(f"DIFF {path}: DcmSwift reads nothing, pydicom {len(raw)} element(s)")
            differences += 1
        elif unknown:
            print(f"DIFF {path}: DcmSwift keeps {unknown}, which pydicom does not read before {last}")
            differences += 1
        else:
            missing = [t for t in known if t not in within]
            print(f"{path}: DcmSwift {len(within)} of the {len(known)} element(s) of pydicom, without {missing}"
                  f"{f', and {len(beyond)} beyond {last}' if beyond else ''}; {failure or 'read completely'}")
        continue
    try:
        dataset = pydicom.dcmread(path, force=True)
        try:
            for element in dataset:
                theirs.append(f"{element.tag.group:04X}{element.tag.element:04X}")
        except Exception:
            pass
    except Exception as error:
        print(f"{path}: pydicom cannot read it ({type(error).__name__}); DcmSwift keeps {len(ours or [])} element(s)")
        continue

    if ours is None:
        print(f"DIFF {path}: DcmSwift reads nothing, pydicom {len(theirs)} element(s)")
        differences += 1
    elif theirs[:len(ours)] != ours:
        print(f"DIFF {path}: DcmSwift {ours} is not a prefix of pydicom {theirs}")
        differences += 1
    else:
        print(f"{path}: DcmSwift {len(ours)}, pydicom {len(theirs)} element(s); {failure or 'read completely'}")
print(f"{len(paths)} file(s), {differences} difference(s)")
sys.exit(1 if differences else 0)
