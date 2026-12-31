# go_deps builds releases of cel-go whose BUILD files name targets that genproto no longer has.
set -eu
patches=$PWD/../bench/bazel-review
gazelle=$PWD
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
app=$(mktemp -d)
cat > "$app/MODULE.bazel" <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "rules_go", version = "0.59.0")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
use_repo(go_deps, "com_github_google_cel_go")
M
cat > "$app/BUILD.bazel" <<'B'
load("@rules_go//go:def.bzl", "go_binary")
go_binary(name = "app", srcs = ["main.go"], deps = ["@com_github_google_cel_go//cel:go_default_library", "@com_github_google_cel_go//ext:go_default_library"])
B
cat > "$app/main.go" <<'G'
package main

import (
	"fmt"

	"github.com/google/cel-go/cel"
	_ "github.com/google/cel-go/ext"
)

func main() {
	env, err := cel.NewEnv()
	if err != nil {
		panic(err)
	}
	ast, issues := env.Compile("1 + 2 == 3")
	if issues.Err() != nil {
		panic(issues.Err())
	}
	program, err := env.Program(ast)
	if err != nil {
		panic(err)
	}
	out, _, err := program.Eval(map[string]any{})
	fmt.Println("cel says", out, err)
}
G
cp .bazelversion "$app/"
# app_with <cel-go version>: exit code in $code
app_with() {
  cd "$app"
  rm -f go.mod go.sum
  go mod init example.com/app > /dev/null 2>&1
  go get github.com/google/cel-go@$1 google.golang.org/genproto@latest google.golang.org/genproto/googleapis/api@latest > /dev/null 2>&1
  go mod tidy > /dev/null 2>&1
  grep "genproto\|cel-go" go.mod
  go run . | grep -q "cel says true" || { echo "ERROR: go itself does not build it"; exit 1; }
  code=0
  bazel run --enable_bzlmod $opts //:app > run.log 2>&1 || code=$?
  tail -n 25 run.log
  cd "$gazelle"
}
for v in v0.12.5 v0.15.3; do
  app_with $v
  [ "$code" != 0 ] || { echo "ERROR: $v builds without the fix"; exit 1; }
  grep -Eq "no such package '@+[^/ ]*org_golang_google_genproto//googleapis/(api/expr/v1alpha1|rpc/status)'" "$app/run.log" || { echo "ERROR: failed for another reason"; exit 1; }
  echo "RESULT base: cel-go $v fails, $(grep -om1 "no such package '[^']*'" "$app/run.log")"
done
app_with v0.30.0
grep -q "cel says true" "$app/run.log" || { echo "ERROR: v0.30.0 fails on the base"; exit 1; }
echo "RESULT base: cel-go v0.30.0 builds"

git apply "$patches/gazelle-cel-go.patch"
for v in v0.12.5 v0.15.3 v0.16.0 v0.30.0; do
  app_with $v
  grep -q "cel says true" "$app/run.log" || { echo "ERROR: $v fails with the fix"; exit 1; }
  echo "RESULT fix: cel-go $v builds and runs with cel and ext"
done
cd tests/bcr/go_mod
bazel test $opts --test_output=errors //...
echo "RESULT covering tests passed"
