#!/usr/bin/env bash
# Usage: rules_powershell.sh [checkout]
set -uo pipefail
cd "${1:-.}" || exit 2
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'

startup=()
case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*) startup+=(--output_user_root=C:/bzl) ;;
esac

echo "commit: $(git rev-parse HEAD)"
bazel ${startup[@]+"${startup[@]}"} version | grep 'Build label'

bazel ${startup[@]+"${startup[@]}"} test --test_output=errors --curses=no --color=no //powershell/...
rc=$?
if [ "$rc" -eq 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL ($rc)"; fi
exit "$rc"
