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
try() {
  local name=$1 code=0
  shift
  "$@" >"$log" 2>&1 || code=$?
  if [[ $code == 0 ]]; then result "$name" "works"; return; fi
  result "$name" "fails, exit $code"
  grep -iE 'error|fatal|cannot|not found|no such' "$log" | tail -n 6 | cut -c1-300 || true
}
launcher() {
  printf '%s/%s' "$PWD" "$(b cquery "$@" --output=starlark --starlark:expr='target.files_to_run.executable.path' //probe:tool 2>/dev/null | tr -d '\r')"
}
direct() { (cd / && "$exe"); }
for kind in bash hermetic; do
  for tree in enable noenable; do
    flags=("--${tree}_runfiles")
    [[ $kind == bash ]] || flags+=("$hermetic")
    what="$kind launcher, --${tree}_runfiles"
    try "$what, build action" b build "${flags[@]}" //probe:action
    try "$what, bazel test" b test "${flags[@]}" --test_output=errors //probe:test
    try "$what, bazel run" b run "${flags[@]}" //probe:tool
    must_pass b build "${flags[@]}" //probe:tool
    exe=$(launcher "${flags[@]}")
    try "$what, started directly" direct
    if direct >/dev/null 2>&1; then
      begin=$(date +%s%N)
      for _ in {1..20}; do direct >/dev/null; done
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
