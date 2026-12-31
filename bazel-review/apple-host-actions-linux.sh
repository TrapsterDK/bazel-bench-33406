# apple_support module map: the Linux targets of the CI, on the base and with the change, with both toolchains.
set -eu
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
status=0
b() { local command="$1"; shift; bazel --nohome_rc "$command" $flags "$@"; }

# use [PATCH...]: the base plus these patches.
use() {
  git reset -q --hard
  git clean -qfd
  local patch
  for patch in "$@"; do git apply "$bench/apple-host-actions-$patch.patch"; done
}

bazel --version
for variant in base change; do
for rules_based in 1 0; do
  if [ "$variant" = base ]; then use; else use test fix; fi
  rc=0
  b test --keep_going --repo_env=APPLE_SUPPORT_RULES_BASED_TOOLCHAIN=$rules_based --build_tests_only=false //test/test_data:multi_arch_cc_binary \
    //test:apple_genrule_platform_tests //test:apple_genrule_test //test:touched_test \
    //tools/http_dmg/... //test/linux_toolchain/... > "$log" 2>&1 || rc=$?
  tail -30 "$log" | cut -c1-400
  passed=$(grep -cE '^//.* PASSED' "$log" || true)
  echo "RESULT Linux targets of the CI, $variant, rules based toolchain $rules_based: exit $rc, $passed passed"
  if [ "$variant" = change ]; then [ "$rc" = 0 ] && [ "$passed" -gt 0 ] || status=1; fi
done
done
use
bazel --nohome_rc shutdown
exit "$status"
