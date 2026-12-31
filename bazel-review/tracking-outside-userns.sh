source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
mkdir -p "$shared"

# linux-sandbox makes the same mount call.
probe() {
  unshare --user --map-root-user --mount true
  local code=$?
  echo "RESULT mount in a user namespace, $(sysctl kernel.apparmor_restrict_unprivileged_userns): exit=$code"
  return $code
}
probe
sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0 || exit 1
probe || exit 1

run() {
  local label=$1 name logs log
  for name in bazel_hardened_sandboxed_worker_test sandboxing_test; do
    touch start
    timed "$label" "//src/test/shell/integration:$name" --sandbox_writable_path="$shared"
    # Only logs of this run: a failed build leaves the previous ones.
    logs=$(find "$(bz info bazel-testlogs 2>/dev/null)/src/test/shell/integration/$name" -name test.log -newer start | sort)
    for log in $logs; do
      grep -hE '^(PASSED|FAILED): test_' "$log" | sed "s/^/$name /"
      grep -hE '^test_[A-Za-z0-9_]+ FAILED: ' "$log" | sed "s/^/RESULT $label $name /" >&2
    done > cases.log
    cat cases.log >> "$label.cases"
    echo "RESULT $label $name shards=$(wc -w <<< "$logs") passed=$(grep -c ' PASSED: ' cases.log) failed=$(grep -c ' FAILED: ' cases.log)" \
      "mount-denied=$(cat /dev/null $logs | grep -c '"mount": Permission denied')"
  done
}
run base
git apply "$P/../bazel-review/tracking-outside.patch" || exit 1
run patch

grep ' FAILED: ' base.cases | sort > base.failed
grep ' FAILED: ' patch.cases | sort > patch.failed
new=$(comm -13 base.failed patch.failed)
echo "RESULT failing only with the patch: ${new:+${new//$'\n'/; }}"
# A case that never finished has no line, so every case that passed on the base has to pass again.
lost=$(comm -23 <(grep ' PASSED: ' base.cases | sort) <(grep ' PASSED: ' patch.cases | sort))
echo "RESULT passing only on the base: ${lost:+${lost//$'\n'/; }}"
[ -s patch.cases ] && [ -z "$new$lost" ]
