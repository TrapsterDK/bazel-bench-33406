#!/usr/bin/env python3
import ctypes
import json
import sys
import time


def burn(seconds):
    end = time.process_time() + seconds
    while time.process_time() < end:
        pass


PR_SET_NAME = 15
ctypes.CDLL(None).prctl(PR_SET_NAME, b"idle-worker")
burn(int(sys.argv[2]) / 1000)
held = bytearray(int(sys.argv[1]) << 20)
for page in range(0, len(held), 4096):
    held[page] = 1

for line in sys.stdin:
    request = json.loads(line)
    burn(0.05)
    with open(request["arguments"][0], "w") as f:
        f.write("done")
    print(json.dumps({"exitCode": 0, "requestId": request.get("requestId", 0)}), flush=True)
