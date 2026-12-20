#!/usr/bin/env python3
"""Exercise the actual status-button, native menu, Settings, and quit action."""

import subprocess
import sys
from pathlib import Path

if len(sys.argv) != 2:
    raise SystemExit("usage: menu-probe.py DEBUG_BINARY")

try:
    result = subprocess.run(
        [str(Path(sys.argv[1]).resolve()), "--menu-bar-probe"],
        capture_output=True, text=True, timeout=20,
    )
except subprocess.TimeoutExpired as error:
    Path("build/menu-probe.txt").write_bytes((error.stdout or b"") + (error.stderr or b""))
    raise SystemExit("Native menu probe timed out; inspect build/menu-probe.txt") from error
Path("build/menu-probe.txt").write_text(result.stdout + result.stderr)
required = [
    "OpenMedia native menu probe opened",
    "OpenMedia settings probe completed",
    "OpenMedia clean termination probe completed",
]
if result.returncode or any(marker not in result.stdout for marker in required):
    raise SystemExit("Native menu interaction probe failed; inspect build/menu-probe.txt")
print("Native status-button, menu, Settings and clean Quit probes passed")
