startup=()
shared=$HOME/shared
[ "$RUNNER_OS" = Windows ] && startup=(--output_user_root=C:/b) && shared=C:/b
bz() {
  local cmd=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$cmd" --color=no --curses=no --noannounce_rc \
    --show_progress_rate_limit=60 --copt=-w --host_copt=-w --repository_cache="$shared/repo_cache" "$@"
}
# check <label> <0 if the tests must pass, 1 if they must fail> <test target> <test filter>
check() {
  local out xml n skipped failed
  bz test --test_output=errors --cache_test_results=no --test_timeout=3000 ${4:+--test_filter="$4"} "$3" > test.log 2>&1
  local got=$?
  out=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')
  xml=$(find "$out/$(echo "${3#//}" | tr : /)" -name test.xml 2>/dev/null | sort -u)
  n=$(cat $xml /dev/null | grep -o '<testcase ' | wc -l)
  skipped=$(cat $xml /dev/null | grep -ciE '<skipped|Skipping test')
  failed=$({ grep -E '^[0-9]+\) |^\[  FAILED  \]|FAILED: test_' test.log; } | sort -u | tr '\n' ' ')
  echo "RESULT $1 exit=$got tests=$n skipped=$skipped failed=[$failed]"
  if [ "$n" -eq 0 ]; then tail -60 test.log; return 1; fi
  if [ "$2" = 0 ]; then
    [ $got = 0 ] || { tail -80 test.log; return 1; }
  else
    # 3 means that tests ran and failed, not that the build broke.
    [ $got = 3 ] || { tail -60 test.log; return 1; }
  fi
}
