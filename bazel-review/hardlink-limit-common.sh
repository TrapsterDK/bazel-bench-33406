startup=()
shared=$HOME/shared
[ "$RUNNER_OS" = Windows ] && startup=(--output_user_root=C:/b) && shared=C:/b
bz() {
  local cmd=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$cmd" --color=no --curses=no --noannounce_rc \
    --show_progress_rate_limit=60 --copt=-w --host_copt=-w --repository_cache="$shared/repo_cache" "$@"
}
# check <label> <0 if the tests must pass, 1 if they must fail> <test filter>
check() {
  local out xml n failed
  bz test --test_output=errors --cache_test_results=no --test_filter="$3" "$SMALL" > test.log 2>&1
  local got=$?
  out=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')
  xml=$(find "$out/${SMALL#//}" "$out/$(echo "${SMALL#//}" | tr : /)" -name test.xml 2>/dev/null | sort -u)
  n=$(cat $xml /dev/null | grep -o '<testcase ' | wc -l)
  failed=$(grep -E '^[0-9]+\) ' test.log | sort -u | tr '\n' ' ')
  echo "RESULT $1 exit=$got tests=$n failed=[$failed]"
  if [ "$n" -eq 0 ]; then tail -60 test.log; return 1; fi
  if [ "$2" = 0 ]; then
    [ $got = 0 ] || { tail -60 test.log; return 1; }
  else
    # 3 means that tests ran and failed, not that the build broke.
    [ $got = 3 ] || { tail -60 test.log; return 1; }
  fi
}
