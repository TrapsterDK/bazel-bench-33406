# What of a Haskell build names the output directory of its configuration, and what a change would save.
source "$(dirname "$0")/nodraft/common.sh"
os=linux
if [[ $RUNNER_OS == Windows ]]; then os=windows; startup=(--output_user_root=C:/_bzl); fi
flags=(--config=$os-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60)
target=//tests/binary-with-lib:binary-with-lib
bin() { b info "${flags[@]}" "$@" bazel-bin 2>/dev/null | tr -d '\r'; }
measure() {
  must_pass b build "${flags[@]}" $target
  local one two name file total=0 differ=0
  one=$(bin)/tests/binary-with-lib
  must_pass b build "${flags[@]}" --platform_suffix=other $target
  two=$(bin --platform_suffix=other)/tests/binary-with-lib
  [[ $one != "$two" && -d $one && -d $two ]] || { echo "WRONG: no two directories: $one $two"; exit 1; }
  while IFS= read -r file; do
    total=$((total + 1))
    cmp -s "$one/$file" "$two/$file" && continue
    differ=$((differ + 1))
    echo "$1 differs: $file"
    grep -aoE '[[:print:]]*(fastbuild|bin/tests/binary-with-lib)[[:print:]]*' "$one/$file" | cut -c1-160 | sort -u | head -n 3 | sed 's/^/    /' || true
  done < <(cd "$one" && find . -type f -not -path '*.runfiles*' | sort)
  (( total > 0 )) || { echo "WRONG: no files"; exit 1; }
  result "$1" "$differ of $total files differ between two configurations"
}
use
cd rules_haskell_tests
measure "without the change"
use haskell-configuration-free
cd rules_haskell_tests
measure "with the change"
must_pass b test "${flags[@]}" --test_output=errors $target //tests/binary-simple/...
result "tests with the change" "passed"
b shutdown
