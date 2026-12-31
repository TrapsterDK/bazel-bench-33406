# The bash launcher against the opt-in hermetic launcher on Windows, with and without a runfiles tree.
source "$(dirname "$0")/nodraft/common.sh"
cd e2e/bzlmod
b() { bazel "${startup[@]}" "$1" --lockfile_mode=off "${@:2}"; }
mkdir probe
cat >probe/BUILD.bazel <<'EOF'
load("@rules_js//js:defs.bzl", "js_binary", "js_run_binary", "js_test")

js_binary(
    name = "tool",
    entry_point = "tool.js",
)

js_test(
    name = "test",
    entry_point = "tool.js",
)

js_run_binary(
    name = "action",
    outs = ["out.txt"],
    args = ["probe/out.txt"],
    tool = ":tool",
)
EOF
cat >probe/tool.js <<'EOF'
if (process.argv[2]) require('fs').writeFileSync(process.argv[2], 'ok')
console.log('program ran')
EOF
hermetic=--@rules_js//js:use_hermetic_launcher
# What a launcher prints when it looks for node in an execroot that it was not started in.
no_execroot="node binary '.*' not found"
wrong=0
# try <works|fails> <name> <command>: records the result, and that it is not what the issue says.
try() {
  local expected=$1 name=$2 code=0 actual=works
  shift 2
  "$@" >"$log" 2>&1 || code=$?
  if [[ $code == 0 ]]; then
    result "$name" "works"
  else
    actual="fails otherwise"
    ! grep -qE "$no_execroot" "$log" || actual=fails
    result "$name" "$actual, exit $code"
    grep -E -m 1 "$no_execroot" "$log" | cut -c1-300 || tail -n 60 "$log"
  fi
  if [[ $actual != "$expected" ]]; then
    wrong=$((wrong + 1))
    echo "WRONG: expected '$expected', got '$actual': $name"
  fi
}
launcher() {
  printf '%s/%s' "$PWD" "$(b cquery "$@" --output=starlark --starlark:expr='target.files_to_run.executable.path' //probe:tool 2>/dev/null | tr -d '\r')"
}
direct() { (cd "$1" && "$exe"); }
execroot=$(b info execution_root 2>/dev/null | tr -d '\r')
for kind in bash hermetic; do
  for tree in enable noenable; do
    flags=("--${tree}_runfiles")
    [[ $kind == bash ]] || flags+=("$hermetic")
    # The issue: without a runfiles tree, the hermetic launcher works only in the execroot. The bash
    # launcher also works in the runfiles directory, where `bazel test` and `bazel run` start.
    in_runfiles=works elsewhere=works
    if [[ $tree == noenable ]]; then
      elsewhere=fails
      [[ $kind == bash ]] || in_runfiles=fails
    fi
    what="$kind launcher, --${tree}_runfiles"
    try works "$what, build action" b build "${flags[@]}" //probe:action
    try $in_runfiles "$what, bazel test" b test "${flags[@]}" --test_output=errors //probe:test
    try $in_runfiles "$what, bazel run" b run "${flags[@]}" //probe:tool
    must_pass b build "${flags[@]}" //probe:tool
    exe=$(launcher "${flags[@]}")
    try works "$what, started directly in the execroot" direct "$execroot"
    try $elsewhere "$what, started directly in /" direct /
    if direct "$execroot" >/dev/null 2>&1; then
      begin=$(date +%s%N)
      for _ in {1..20}; do direct "$execroot" >/dev/null; done
      result "$what, one start" "$(( ($(date +%s%N) - begin) / 20000000 )) ms"
    fi
  done
done
node=$(ls -d D:/b/external/*nodejs_windows_amd64*/bin/nodejs/node.exe D:/b/external/*nodejs_windows_amd64*/node.exe 2>/dev/null | head -n 1) || true
if [[ -n $node ]]; then
  begin=$(date +%s%N)
  for _ in {1..20}; do "$node" probe/tool.js >/dev/null; done
  result "node alone, one start" "$(( ($(date +%s%N) - begin) / 20000000 )) ms"
fi
(( wrong == 0 )) || { echo "WRONG: $wrong results are not what the issue says"; exit 1; }
