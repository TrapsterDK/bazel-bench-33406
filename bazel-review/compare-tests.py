"""Compares the test.xml of two runs of a test target. Fails if a test that passed before doesn't pass after."""

import collections
import sys
import xml.etree.ElementTree as ET


def outcomes(path):
    try:
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError) as e:
        sys.exit(f"RESULT {sys.argv[1]} BAD: {e}")
    result = {}
    for case in root.iter("testcase"):
        bad = case.find("failure") is not None or case.find("error") is not None
        skipped = case.find("skipped") is not None
        result[f"{case.get('classname')}.{case.get('name')}"] = "failed" if bad else "skipped" if skipped else "passed"
    return result


before, after = outcomes(sys.argv[2]), outcomes(sys.argv[3])
broken = sorted(name for name, outcome in before.items() if outcome == "passed" and after.get(name) != "passed")
for label, result in (("before", before), ("after", after)):
    print(f"{sys.argv[1]} {label}: {dict(collections.Counter(result.values()))}")
    print("  failed: " + (", ".join(sorted(n for n, o in result.items() if o == "failed")) or "none"))
for name in sorted(after):
    if "createdirector" in name.lower():
        print(f"  {name}: {before.get(name)} before, {after[name]} after")
good = "passed" in after.values() and not broken
print(f"RESULT {sys.argv[1]} {'no test broken' if good else 'BAD'}: {', '.join(broken)}")
sys.exit(not good)
