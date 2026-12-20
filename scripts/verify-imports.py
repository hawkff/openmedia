#!/usr/bin/env python3
"""Reject known startup-incompatible or out-of-scope integrations."""

import subprocess
import sys
from pathlib import Path

FORBIDDEN = (
    "SwiftUIHidden", "_GraphValueV10unsafeCast", "MediaRemote",
    "CoreBrightness", "DisplayServices", "CloudKit",
)


def rejected_imports(text):
    return [line for line in text.splitlines()
            if any(symbol in line for symbol in FORBIDDEN)]


if sys.argv[1:] == ["--self-test"]:
    assert not rejected_imports("CoreAudio _AudioObjectGetPropertyData")
    assert rejected_imports("SwiftUI _GraphValueV10unsafeCast") == [
        "SwiftUI _GraphValueV10unsafeCast"
    ]
    assert rejected_imports("CloudKit _CKContainer")
    print("Import policy self-check passed")
else:
    if len(sys.argv) != 2:
        raise SystemExit("usage: verify-imports.py BINARY")
    binary = Path(sys.argv[1])
    output = subprocess.check_output(["dyld_info", "-imports", str(binary)], text=True)
    Path("build/imports.txt").write_text(output)
    rejected = rejected_imports(output)
    if rejected:
        raise SystemExit("Unexpected imports:\n" + "\n".join(rejected))
    print("Import policy passed")
