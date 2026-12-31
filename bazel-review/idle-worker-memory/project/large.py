#!/usr/bin/env python3
import ctypes
import sys

PR_SET_NAME = 15
ctypes.CDLL(None).prctl(PR_SET_NAME, b"large-action")
memory = bytearray(int(sys.argv[1]) << 20)
block = b"\1" * (1 << 20)
for _ in range(int(sys.argv[2])):
    for start in range(0, len(memory), len(block)):
        memory[start:start + len(block)] = block
with open(sys.argv[3], "w") as f:
    f.write("done")
