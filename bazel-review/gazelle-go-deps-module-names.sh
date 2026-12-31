# A Go module's own MODULE.bazel names repositories that its go_deps repository can't see.
# Since v0.27.0, the one of cel-go calls the Bazel module cel-spec (cel.dev/expr) @dev_cel_expr.
set -eu
patches=$PWD/../bench/bazel-review
gazelle=$PWD
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
workspace="--noenable_bzlmod --enable_workspace"
name=TestGoRepositoryModeModuleFileNames
cel=@com_github_google_cel_go//cel:go_default_library
# This one also loads proto_library.
proto=@com_github_google_cel_go//test/proto3pb:go_default_library
app=$(mktemp -d)
cp .bazelversion "$app/"
: > "$app/BUILD.bazel"
cat > "$app/main.go" <<'G'
package main

import (
	_ "github.com/google/cel-go/cel"
	_ "github.com/google/cel-go/test/proto3pb"
)

func main() {}
G
cat > "$app/MODULE.bazel" <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "rules_go", version = "0.64.0")
bazel_dep(name = "cel-spec", version = "0.25.1")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
go_deps.gazelle_override(
    path = "github.com/google/cel-go",
    build_file_generation = "on",
    directives = ["gazelle:go_naming_convention go_default_library"],
)
use_repo(go_deps, "com_github_google_cel_go")
M
cd "$app"
go mod init example.com/app > /dev/null 2>&1
go get github.com/google/cel-go@v0.30.0 > /dev/null 2>&1
go mod tidy > /dev/null 2>&1
grep "cel-go\|cel.dev" go.mod
go build -o /dev/null . || { echo "ERROR: go itself does not build it"; exit 1; }
resolved=$(bazel mod graph $opts 2> /dev/null | grep -om1 'cel-spec@[0-9.]*' || true)
[ "$resolved" = cel-spec@0.25.1 ] || { echo "ERROR: resolved '$resolved'"; exit 1; }

# app_build and unit_test leave the exit code in $code
app_build() {
  cd "$app"
  code=0
  bazel build $opts $cel $proto > run.log 2>&1 || code=$?
  tail -n 25 run.log
}
unit_test() {
  cd "$gazelle"
  code=0
  bazel test $opts $workspace --test_output=all --test_arg=-test.v --test_filter="^$name\$" //cmd/gazelle:gazelle_test > "$app/test.log" 2>&1 || code=$?
  tail -n 60 "$app/test.log"
  grep -q "=== RUN  *$name" "$app/test.log" || { echo "ERROR: $name did not run"; exit 1; }
}

app_build
[ "$code" != 0 ] || { echo "ERROR: builds without the fix"; exit 1; }
grep -q "No repository visible as '@dev_cel_expr'" run.log || { echo "ERROR: failed for another reason"; exit 1; }
echo "RESULT base: cel-go v0.30.0 fails, no repository visible as @dev_cel_expr"
git -C "$gazelle" apply "$patches/gazelle-go-deps-module-names-test.patch"
unit_test
[ "$code" = 3 ] && grep -q -- "--- FAIL: $name" "$app/test.log" && grep -q "@my_dep//bar" "$app/test.log" || { echo "ERROR: $name does not fail as expected, exit code $code"; exit 1; }
echo "RESULT base: $name fails"

git -C "$gazelle" apply "$patches/gazelle-go-deps-module-names-fix.patch"
unit_test
[ "$code" = 0 ] && grep -q -- "--- PASS: $name" "$app/test.log" || { echo "ERROR: $name fails with the fix"; exit 1; }
echo "RESULT fix: $name passes"
app_build
[ "$code" = 0 ] || { echo "ERROR: does not build with the fix"; exit 1; }
# Without --consistent_labels, query prints @cel-spec, the name this module sees.
bazel query $opts --consistent_labels "labels(deps, $cel)" > deps.log 2> query.log || { cat query.log; echo "ERROR: query fails"; exit 1; }
label=$(grep -E "^@@cel-spec[+~]//" deps.log || true)
[ -n "$label" ] && ! grep -q dev_cel_expr deps.log || { cat deps.log; echo "ERROR: cel.dev/expr does not come from cel-spec"; exit 1; }
echo "RESULT fix: cel-go v0.30.0 builds, cel.dev/expr is $label"

cd "$gazelle"
bazel test $opts $workspace --test_output=errors //cmd/gazelle:gazelle_test //config/... //internal/module/... //language/... //v2/... > "$app/cover.log" 2>&1 || { tail -n 150 "$app/cover.log"; echo "ERROR: covering tests fail"; exit 1; }
tail -n 40 "$app/cover.log"
grep -Eq '^//cmd/gazelle:gazelle_test +.*PASSED' "$app/cover.log" || { echo "ERROR: gazelle_test did not run"; exit 1; }
echo "RESULT covering tests passed, $(grep -Ec '^//.* PASSED' "$app/cover.log") targets"
cd tests/bcr/go_mod
bazel test $opts --test_output=errors //...
echo "RESULT tests/bcr/go_mod passed"
