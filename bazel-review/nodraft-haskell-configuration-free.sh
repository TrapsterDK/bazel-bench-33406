# What of a Haskell build names the output directory of its configuration, and what a change would save.
# Interface files also differ by an empty -optP@ file; that has its own change, so they are counted apart.
source "$(dirname "$0")/nodraft/common.sh"
os=linux
packages=(binary-with-lib)
targets=(//tests/binary-with-lib:binary-with-lib)
if [[ $RUNNER_OS == Windows ]]; then
  os=windows
  startup=(--output_user_root=C:/_bzl)
else
  # Links the shared C libraries cbits and cbits-indirect.
  packages+=(indirect-link)
  targets+=(//tests/indirect-link:indirect-link-dynamic)
fi
flags=(--config=$os-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60)
bin() { b info "${flags[@]}" "$@" bazel-bin 2>/dev/null | tr -d '\r'; }
# Prints a path of the output directory that GHC wrote into the binary $1.
named_by_ghc() {
  if [[ $os == windows ]]; then grep -aoE 'name="[^"]*bazel-out[^"]*"' "$1.exe"; else readelf -p .debug-ghc-link-info "$1" 2>/dev/null | grep -oE 'bazel-out/[^ ",]*'; fi | sort -u | head -n 1
}
measure() {
  local one two package file total differ interfaces paths
  must_pass b build "${flags[@]}" "${targets[@]}"
  must_pass b build "${flags[@]}" --platform_suffix=other "${targets[@]}"
  for package in "${packages[@]}"; do
    one=$(bin)/tests/$package
    two=$(bin --platform_suffix=other)/tests/$package
    [[ $one != "$two" && -d $one && -d $two ]] || { echo "WRONG: no two directories: $one $two"; exit 1; }
    total=0 differ=0 interfaces=0
    while IFS= read -r file; do
      if [[ $file == *hi ]]; then
        cmp -s "$one/$file" "$two/$file" || interfaces=$((interfaces + 1))
        continue
      fi
      total=$((total + 1))
      cmp -s "$one/$file" "$two/$file" && continue
      differ=$((differ + 1))
      echo "$1 differs: $package/$file"
      grep -aoE '[[:print:]]*(fastbuild|bin/tests/)[[:print:]]*' "$one/$file" | cut -c1-160 | sort -u | head -n 3 | sed 's/^/    /' || true
    done < <(cd "$one" && find . -type f -not -path '*.runfiles*' | sort)
    (( total > 0 )) || { echo "WRONG: no files"; exit 1; }
    result "$1, $package" "$differ of $total files differ between two configurations, and $interfaces interface files"
  done
  file=$(bin)/tests/binary-with-lib/binary-with-lib
  [[ -f $file || -f $file.exe ]] || { echo "WRONG: no binary $file"; exit 1; }
  paths=$(named_by_ghc "$file" || true)
  if [[ $os == windows ]]; then package=manifest; else package=.debug-ghc-link-info; fi
  result "$1, $package of binary-with-lib" "${paths:-does not name the output directory}"
  if [[ $2 == base ]]; then
    [[ -n $paths ]] || { echo "WRONG: the $package does not name the output directory"; exit 1; }
  elif [[ $os == windows && -n $paths ]]; then
    # On Linux the change discards the section only for LLD, so there it is only printed.
    echo "WRONG: the manifest still names the output directory"; exit 1
  fi
  if [[ $os == linux ]]; then
    paths=$( (grep -rlE --include='*.conf' -e '-L[^ ]*bazel-out/' "$(bin)/tests/indirect-link" || true) | wc -l | tr -d ' ')
    result "$1, package configurations with -L<output directory>" "$paths"
    if [[ $2 == base ]]; then (( paths > 0 )); else (( paths == 0 )); fi || { echo "WRONG: unexpected number of -L"; exit 1; }
  fi
}
use
cd rules_haskell_tests
measure "without the change" base
use haskell-configuration-free
cd rules_haskell_tests
measure "with the change" change
tests=(//tests/binary-with-lib:binary-with-lib //tests/binary-simple/...)
[[ $os == windows ]] || tests+=(//tests/indirect-link:indirect-link-dynamic //tests/indirect-link:indirect-link-static)
must_pass b test "${flags[@]}" --test_output=errors "${tests[@]}"
result "tests with the change" "passed"
b shutdown
