"""Turns a --execution_log_json_file into one TSV row per spawn.

Usage: python spawns.py <exec.json> <arm> <round>
Columns: arm round mnemonic runner inputs input_mb setup_ms exec_ms total_ms
"""

import json
import sys


def seconds(d):
    # Durations are protobuf JSON strings such as "0.123s".
    return float(d.rstrip("s")) if d else 0.0


path, arm, rnd = sys.argv[1:4]
text = open(path, encoding="utf-8").read()
dec = json.JSONDecoder()
pos = 0
while True:
    while pos < len(text) and text[pos].isspace():
        pos += 1
    if pos >= len(text):
        break
    spawn, pos = dec.raw_decode(text, pos)
    m = spawn.get("metrics", {})
    inputs = spawn.get("inputs", [])
    size = sum(int(i.get("digest", {}).get("sizeBytes", 0)) for i in inputs)
    print(
        "\t".join(
            [
                arm,
                rnd,
                spawn.get("mnemonic", ""),
                spawn.get("runner", ""),
                str(len(inputs)),
                "%.1f" % (size / 1e6),
                "%.1f" % (1000 * seconds(m.get("setupTime"))),
                "%.1f" % (1000 * seconds(m.get("executionWallTime"))),
                "%.1f" % (1000 * seconds(m.get("totalTime"))),
            ]
        )
    )
