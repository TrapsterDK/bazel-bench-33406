"""Fails if a named test has no passed, uncached result in a build event file."""

import json
import sys

ran = {}
with open(sys.argv[1]) as f:
    for line in f:
        event = json.loads(line)
        label = event["id"].get("testResult", {}).get("label")
        if label and "testResult" in event:
            result = event["testResult"]
            cached = result.get("cachedLocally") or result.get("executionInfo", {}).get("cachedRemotely")
            ran.setdefault(label.removeprefix("@@"), []).append("CACHED" if cached else result.get("status"))

bad = 0
for test in sys.argv[2:]:
    results = ran.get(test, ["NOT RUN"])
    bad += results[-1] != "PASSED"
    print(test, ", ".join(results))
print(f"{len(sys.argv) - 2 - bad} of {len(sys.argv) - 2} named tests ran and passed")
sys.exit(1 if bad else 0)
