#!/usr/bin/env bash
# Usage: rules_perl.sh [checkout]
set -uo pipefail
cd "${1:-.}" || exit 2
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'

startup=(--windows_enable_symlinks)
case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*) startup+=(--output_user_root=C:/bzl) ;;
esac

echo "commit: $(git rev-parse HEAD)"
bazel "${startup[@]}" version | grep 'Build label'

log=$(mktemp)
bazel "${startup[@]}" test --enable_runfiles --nocache_test_results --test_output=all \
    --test_env=RULES_PERL_DEBUG=1 --curses=no --color=no //test/entrypoint/... 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}

# The new test skips itself without a runfiles tree, which would prove nothing here.
if [ "$rc" -eq 0 ] && ! grep -q '^ok 1 - \$0 is relative' "$log"; then
    echo "script_path_test was skipped"
    rc=1
fi
rm -f "$log"
if [ "$rc" -eq 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL ($rc)"; fi
exit "$rc"
