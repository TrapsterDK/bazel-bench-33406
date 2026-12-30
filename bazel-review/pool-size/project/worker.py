#!/usr/bin/env python3
import json
import sys
import time


def burn(seconds):
    end = time.process_time() + seconds
    while time.process_time() < end:
        pass


for line in sys.stdin:
    request = json.loads(line)
    burn(0.002)
    time.sleep(0.03)
    with open(request["arguments"][0], "w") as f:
        f.write("done")
    print(json.dumps({"exitCode": 0, "requestId": request.get("requestId", 0)}), flush=True)
