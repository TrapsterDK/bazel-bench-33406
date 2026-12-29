#!/bin/bash
# rust.sh <patch> <test pattern...>: the tests; on macOS also the version in the objects of a library, after and before.
set -uo pipefail
patch=$1; shift
failed=0
bazel test --noannounce_rc "$@" || { echo "RESULT tests fail"; failed=1; }
if [ "$RUNNER_OS" = macOS ]; then
  look() { # look <label> <flags...>
    local label=$1 rlib; shift
    bazel build --noannounce_rc "$@" //test/unit/apple_deployment_target:lib //zz_cc:cc || { failed=1; return; }
    rlib=$(bazel cquery --noannounce_rc "$@" --output=files //test/unit/apple_deployment_target:lib 2>/dev/null | grep rlib | head -1)
    a=$(bazel cquery --noannounce_rc "$@" --output=files //zz_cc:cc 2>/dev/null | grep '\.a$\|\.lo$' | head -1)
    for f in "$rlib" "$a"; do
      echo "RESULT $label $* $(basename "$f"): $(otool -l "$f" 2>/dev/null | grep -A4 LC_BUILD_VERSION | grep minos | sort | uniq -c | xargs) $(otool -l "$f" 2>/dev/null | grep -A3 LC_VERSION_MIN | grep version | sort | uniq -c | xargs)"
    done
  }
  mkdir zz_cc; echo 'int zz_cc(void) { return 1; }' > zz_cc/cc.c
  printf 'load("@rules_cc//cc:cc_library.bzl", "cc_library")\ncc_library(name = "cc", srcs = ["cc.c"])\n' > zz_cc/BUILD.bazel
  look after; look after --macos_minimum_os=13.0
  patch -R -p1 < "$patch"; reverted=1
  look before; look before --macos_minimum_os=13.0
fi
[ -n "${reverted:-}" ] || patch -R -p1 < "$patch"
if bazel test --noannounce_rc //test/unit/apple_deployment_target/... > before.log 2>&1; then echo "RESULT before the change: the tests pass"; else echo "RESULT before the change: the tests fail"; fi
grep -E '^//test/unit/apple.*(PASSED|FAILED)|^ERROR' before.log | cut -c1-250 | head -20
echo "RESULT failed=$failed"; exit $failed
