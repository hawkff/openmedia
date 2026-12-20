#!/usr/bin/env python3
"""Probe the DEBUG guard exclusively on fresh, private test notification names."""

import ctypes
import os
import select
import subprocess
import sys
import time
import uuid
from pathlib import Path


class TestState:
    def __init__(self):
        self.name = "dev.openmedia.hud.test." + uuid.uuid4().hex
        self.api = ctypes.CDLL("/usr/lib/system/libsystem_notify.dylib")
        self.api.notify_register_check.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)]
        self.api.notify_get_state.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint64)]
        self.api.notify_set_state.argtypes = [ctypes.c_int, ctypes.c_uint64]
        self.api.notify_cancel.argtypes = [ctypes.c_int]
        for name in ("notify_register_check", "notify_get_state", "notify_set_state", "notify_cancel"):
            getattr(self.api, name).restype = ctypes.c_uint32
        self.token = ctypes.c_int()
        self.check(self.api.notify_register_check(self.name.encode("ascii"), ctypes.byref(self.token)))

    @staticmethod
    def check(status):
        if status != 0:
            raise RuntimeError(f"Test notification API failed: {status}")

    def read(self):
        value = ctypes.c_uint64()
        self.check(self.api.notify_get_state(self.token, ctypes.byref(value)))
        return value.value

    def write(self, value):
        self.check(self.api.notify_set_state(self.token, value))

    def close(self):
        try:
            self.write(0)
        finally:
            self.check(self.api.notify_cancel(self.token))


class Guard:
    def __init__(self, binary, state):
        self.process = subprocess.Popen(
            [str(binary), "--test-channel", state.name],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            bufsize=0,
        )
        self.buffer = bytearray()

    def line(self, timeout=3):
        deadline = time.monotonic() + timeout
        while b"\n" not in self.buffer:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([self.process.stdout], [], [], remaining)[0]:
                raise RuntimeError("Guard response timed out")
            chunk = os.read(self.process.stdout.fileno(), 256)
            if not chunk:
                raise RuntimeError("Guard closed stdout before the expected response")
            self.buffer.extend(chunk)
            if len(self.buffer) > 1024:
                raise RuntimeError("Guard response exceeded protocol bound")
        line, _, self.buffer = self.buffer.partition(b"\n")
        return line.decode("ascii")

    def expect(self, line):
        actual = self.line()
        if actual != line:
            raise RuntimeError(f"Expected {line!r}, received {actual!r}")

    def close_input(self):
        if not self.process.stdin.closed:
            self.process.stdin.close()

    def finish(self, expected=0):
        result = self.process.wait(timeout=3)
        if result != expected:
            raise RuntimeError(f"Unexpected guard exit status: {result}")

    def close(self):
        self.close_input()
        self.process.wait(timeout=5)
        self.process.stdout.close()


def probe(binary):
    state = TestState()
    guard = None
    try:
        state.write(7)
        guard = Guard(binary, state)
        guard.expect("ERROR busy")
        guard.finish(expected=1)
        assert state.read() == 7, "Busy shared state was stolen"
        guard.close()

        state.write(0)
        guard = Guard(binary, state)
        guard.expect("READY")
        assert state.read() == 1, "READY preceded suppression"
        for _ in range(5):
            guard.process.stdin.write(b"H\n")
            time.sleep(0.5)
        assert state.read() == 1, "Heartbeats did not retain the lease"
        guard.close_input()
        guard.expect("RELEASED")
        guard.finish()
        assert state.read() == 0, "EOF did not restore native state"
        guard.close()

        guard = Guard(binary, state)
        guard.expect("READY")
        assert state.read() == 1
        # Keep stdin open but send no heartbeat, as for a hung parent.
        guard.expect("RELEASED")
        guard.finish()
        assert state.read() == 0, "Heartbeat timeout did not restore native state"
        guard.close()

        guard = Guard(binary, state)
        guard.expect("READY")
        state.write(9)
        guard.expect("LOST")
        guard.expect("RELEASED")
        guard.finish()
        assert state.read() == 9, "Changed shared state was overwritten"
    finally:
        try:
            if guard is not None:
                guard.close()
        finally:
            state.close()


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.platform != "darwin":
        raise SystemExit("usage (macOS only): hud-guard-probe.py DEBUG_HELPER")
    helper = Path(sys.argv[1]).resolve(strict=True)
    probe(helper)
    print("HUD guard busy, readiness, heartbeat, EOF, timeout and no-clobber probes passed on unique test channels")
