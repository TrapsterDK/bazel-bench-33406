"""Usage: <build events> <label=STATUS>... Fails unless each test ran, uncached, with that status."""

import json
import sys

ran = {}
with open(sys.argv[1], encoding="utf-8") as f:
    for line in f:
        event = json.loads(line)
        label = event["id"].get("testResult", {}).get("label")
        if label and "testResult" in event:
            result = event["testResult"]
            cached = result.get("cachedLocally") or result.get("executionInfo", {}).get("cachedRemotely")
            ran[label.removeprefix("@@")] = "CACHED" if cached else result.get("status")

bad = 0
for item in sys.argv[2:]:
    label, _, wanted = item.rpartition("=")
    status = ran.get(label, "NOT RUN")
    bad += status != wanted
    print("ok " if status == wanted else "BAD", label, status, "wanted", wanted)
total = len(sys.argv) - 2
print(f"{total - bad} of {total} tests as wanted")
sys.exit(0 if total and not bad else 1)
