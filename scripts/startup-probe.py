#!/usr/bin/env python3
"""Exercise startup without interacting with audio controls."""

import subprocess
import sys
from pathlib import Path

if len(sys.argv) != 3:
    raise SystemExit("usage: startup-probe.py DEBUG_BINARY RELEASE_BINARY")

debug = subprocess.run(
    [str(Path(sys.argv[1]).resolve()), "--smoke-test"],
    capture_output=True, text=True, timeout=15,
)
Path("build/startup.txt").write_text(debug.stdout + debug.stderr)
if debug.returncode or "OpenMedia startup probe completed" not in debug.stdout:
    raise SystemExit("Debug startup probe failed; inspect build/startup.txt")

release = subprocess.Popen(
    [str(Path(sys.argv[2]).resolve()), "--startup-probe"], stdout=subprocess.PIPE,
    stderr=subprocess.PIPE, text=True,
)
try:
    try:
        release.wait(timeout=2)
    except subprocess.TimeoutExpired:
        pass
    else:
        raise SystemExit("Release process exited during startup")
finally:
    if release.poll() is None:
        release.terminate()
    try:
        stdout, stderr = release.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        release.kill()
        stdout, stderr = release.communicate(timeout=5)
    Path("build/release-startup.txt").write_text(stdout + stderr)

print("Debug and release startup probes passed; no control interaction performed")
