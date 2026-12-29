P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ "$RUNNER_OS" = Windows ]; then
  P=$(cygpath -m "$P")
  startup=(--output_user_root=C:/b)
  shared=C:/b
else
  startup=()
  shared=$HOME/shared
fi
bz() {
  local cmd=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$cmd" --color=no --curses=no --noannounce_rc \
    --show_progress_rate_limit=60 --verbose_failures --copt=-w --host_copt=-w \
    --repository_cache="$shared/repo_cache" "$@"
}
tests() {
  bz test --test_output=errors --keep_going \
    --test_env=REPOSITORY_CACHE="$shared/repo_cache" --test_env=TEST_INSTALL_BASE="$shared/install_base" \
    --test_env=BAZEL_SH --test_env=BAZEL_VC --test_env=JAVA_HOME "$@"
}
variant() {
  git checkout -q -- src/test
  for p in "$@"; do
    [ "$p" = master ] || git apply "$P/$p.patch" || exit 1
  done
  echo "VARIANT $* $(git diff --stat | tail -1)"
}
timed() {
  local label=$1 target=$2 start=$SECONDS
  shift 2
  tests --cache_test_results=no --test_timeout=3000 "$target" "$@" > out.log 2>&1
  local code=$?
  cat out.log
  local summary
  summary=$(grep -E "^${target} +.*(PASSED|FAILED|TIMEOUT|FLAKY)|Stats over" out.log | tr -s ' ' | tr '\n' ' ')
  echo "RESULT $label exit=$code wall=$((SECONDS - start))s $summary"
  local out
  out=$(bz info output_path 2>/dev/null | tr -d '\r')
  find "$out"/*/testlogs/"$(echo "${target#//}" | tr : /)" -name test.xml | sort | while read -r f; do
    grep -oE "<testcase name=[\"'][^\"']+[\"'][^>]*time=[\"'][0-9.]+[\"']" "$f" |
      sed -E "s/<testcase name=.([^\"']+).*time=.([0-9.]+)./METHOD $label \1 \2/"
  done
}
