# The bash launcher against the opt-in hermetic launcher on Windows, with and without a runfiles tree.
source "$(dirname "$0")/nodraft/common.sh"
cd e2e/bzlmod
b() { bazel "${startup[@]}" "$1" --lockfile_mode=off "${@:2}"; }
# Programs that Git Bash starts for a user do not have these two, and the bash launcher needs the
# paths it gives to node converted. Labels must not be converted, so flags with a label go in .bazelrc.
as_user() { (unset MSYS_NO_PATHCONV MSYS2_ARG_CONV_EXCL; "$@"); }
printf '\nbuild:hermetic --@rules_js//js:use_hermetic_launcher\n' >>.bazelrc
mkdir probe
cat >probe/BUILD.bazel <<'EOF'
load("@rules_js//js:defs.bzl", "js_binary", "js_run_binary", "js_test")

js_binary(
    name = "tool",
    entry_point = "tool.cjs",
)

js_test(
    name = "test",
    entry_point = "tool.cjs",
)

js_run_binary(
    name = "action",
    outs = ["out.txt"],
    args = ["probe/out.txt"],
    tool = ":tool",
)
EOF
cat >probe/tool.cjs <<'EOF'
if (process.argv[2]) require('fs').writeFileSync(process.argv[2], 'ok')
console.log('program ran')
EOF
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
  printf '%s/%s' "$PWD" "$(b cquery "$@" --output=starlark --starlark:expr='target.files_to_run.executable.path' 'config(//probe:tool, target)' 2>/dev/null | tr -d '\r')"
}
# direct <directory> <BAZEL_BINDIR> <command>: starts it without Bazel. Every js_binary needs BAZEL_BINDIR
# then: the output directory in the execroot, as js_run_binary sets it, and "." anywhere else.
direct() { (cd "$1" && export BAZEL_BINDIR=$2 && shift 2 && as_user "$@"); }
execroot=$(b info execution_root 2>/dev/null | tr -d '\r')
for kind in bash hermetic; do
  for tree in enable noenable; do
    flags=("--${tree}_runfiles")
    [[ $kind == bash ]] || flags+=(--config=hermetic)
    # The issue: without a runfiles tree, the hermetic launcher works only in the execroot. The bash
    # launcher also works where `bazel test` starts, in <runfiles>/_main. `bazel run` starts in <runfiles>.
    in_test=works in_run=works elsewhere=works
    if [[ $tree == noenable ]]; then
      in_run=fails elsewhere=fails
      [[ $kind == bash ]] || in_test=fails
    fi
    what="$kind launcher, --${tree}_runfiles"
    try works "$what, build action" b build "${flags[@]}" //probe:action
    try $in_test "$what, bazel test" b test "${flags[@]}" --test_output=errors //probe:test
    try $in_run "$what, bazel run" as_user b run "${flags[@]}" probe:tool
    must_pass b build "${flags[@]}" //probe:tool
    exe=$(launcher "${flags[@]}")
    bindir=$(grep -oE 'bazel-out/[^/]+/bin' <<<"$exe" | head -n 1)
    try works "$what, started directly in the execroot" direct "$execroot" "$bindir" "$exe"
    try $elsewhere "$what, started directly outside the execroot" direct / . "$exe"
    if direct "$execroot" "$bindir" "$exe" >/dev/null 2>&1; then
      begin=$(date +%s%N)
      for _ in {1..20}; do direct "$execroot" "$bindir" "$exe" >/dev/null; done
      result "$what, one start" "$(( ($(date +%s%N) - begin) / 20000000 )) ms"
    fi
  done
done
node=$(ls -d D:/b/external/*nodejs_windows_amd64*/bin/nodejs/node.exe D:/b/external/*nodejs_windows_amd64*/node.exe 2>/dev/null | head -n 1) || true
if [[ -n $node ]]; then
  begin=$(date +%s%N)
  for _ in {1..20}; do direct "$PWD" . "$node" probe/tool.cjs >/dev/null; done
  result "node alone, one start" "$(( ($(date +%s%N) - begin) / 20000000 )) ms"
fi
(( wrong == 0 )) || { echo "WRONG: $wrong results are not what the issue says"; exit 1; }
