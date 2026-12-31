set -euo pipefail
patches=$(cd ../bench/bazel-review/nodraft && pwd)
root=$PWD
log=$(mktemp)
startup=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_base=D:/b)
  patches=$(cygpath -m "$patches")
fi

b() { bazel ${startup[@]+"${startup[@]}"} "$@"; }

use() {
  cd "$root"
  git reset -q --hard
  git clean -qfd
  for patch in "$@"; do git apply "$patches/$patch.patch"; done
  echo "=== ${*:-base}"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 150 "$log"; echo "WRONG: failed"; exit 1; }
  tail -n 6 "$log"
  if [[ "$*" =~ ^(b|on\ with|on\ without)\ test\  ]]; then
    grep -qE 'out of [1-9][0-9]* tests?: .*pass' "$log" || { echo "WRONG: no tests ran"; exit 1; }
  fi
  echo "RESULT pass: $*"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 150 "$log"; echo "WRONG: other failure"; exit 1; }
  echo "RESULT fails as expected: $*"
}

# A second output base, to compare what two builds wrote. Two output bases on one machine share the
# repo contents cache, and with it the path of Ruby. Another machine has its own cache, so this does too.
other() {
  local base=$HOME/other-base
  [[ ${RUNNER_OS:-} != Windows ]] || base=D:/o
  echo "common --repo_contents_cache=$base-contents" >"$base.bazelrc"
  bazel "--output_base=$base" "--bazelrc=$base.bazelrc" "$@"
}

result() { echo "RESULT $1: $2"; }

# compare <name> <target> <directory in the output directory of the target's repository>
# Builds the target in both output bases and sets `differ` to the number of different files.
compare() {
  local name=$1 target=$2 one two file
  must_pass b build "$target"
  must_pass other build "$target"
  file=$(b cquery --output=files "$target" 2>/dev/null | tr -d '\r' | grep -m 1 -E "$3") || { echo "WRONG: $target has no $3"; exit 1; }
  one=$(b info execution_root 2>/dev/null | tr -d '\r')/$file
  two=$(other info execution_root 2>/dev/null | tr -d '\r')/$file
  [[ -d $one && -d $two ]] || { echo "WRONG: no directory $one or $two"; exit 1; }
  local code=0
  diff -rq "$one" "$two" >"$log" || code=$?
  (( code < 2 )) || { cat "$log"; echo "WRONG: diff failed"; exit 1; }
  differ=$(wc -l <"$log" | tr -d ' ')
  result "$name" "$differ of $(find "$one" -type f | wc -l | tr -d ' ') files differ between two output bases"
  sed "s|$one/||; s|$two.*||" "$log" | head -n 15
  # What is different in the first two extensions.
  local extensions
  extensions=$(sed -n "s|^Files $one/\\(.*\\) and $two/.* differ\$|\\1|p" "$log" | grep -E '\.(so|bundle)$' | head -n 2) || true
  for file in $extensions; do
    echo "difference in $file:"
    diff <(strings -a "$one/$file") <(strings -a "$two/$file") | head -n 20 || true
    [[ ${RUNNER_OS:-} != macOS ]] || diff <(nm -ap "$one/$file"; otool -l "$one/$file") <(nm -ap "$two/$file"; otool -l "$two/$file") | head -n 20 || true
  done
}
