"""Fails unless every Scalac action of an execution log ran in a worker with mapped paths."""

import json
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    text = f.read()
decoder = json.JSONDecoder()
position = total = mapped = 0
runners = set()
while position < len(text):
    if text[position].isspace():
        position += 1
        continue
    spawn, position = decoder.raw_decode(text, position)
    if spawn.get("mnemonic") == "Scalac":
        total += 1
        runners.add(spawn.get("runner"))
        paths = [a for a in spawn["commandArgs"] if "bazel-out/" in a]
        mapped += bool(paths) and all("bazel-out/cfg/" in a for a in paths)
print(f"{mapped} of {total} Scalac actions have mapped paths, runners: {sorted(map(str, runners))}")
sys.exit(0 if mapped == total > 0 and runners == {"worker"} else 1)
