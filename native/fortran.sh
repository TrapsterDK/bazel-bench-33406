#!/bin/bash
# Runs the unit tests; with "before" also the tests of the change on the rules before it, which must fail.
set -uo pipefail
failed=0
bazel test --noannounce_rc //test/unit/... || { echo "RESULT unit tests fail"; failed=1; }
if [ "${2:-}" = before ]; then
  patch -R -p1 < "$1"
  bazel test --noannounce_rc //test/unit/source_forms/... && { echo "source_forms passes before"; failed=1; }
  bazel test --noannounce_rc //test/unit/scanner/... && { echo "scanner passes before"; failed=1; }
fi
echo "RESULT failed=$failed"; exit $failed
