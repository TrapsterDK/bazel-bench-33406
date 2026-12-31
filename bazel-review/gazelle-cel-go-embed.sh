# cel-go v0.26.1 embeds a file through the package //cel/templates. Does it still build when Gazelle updates its BUILD files?
set -eu
patches=$PWD/../bench/bazel-review
gazelle=$PWD
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
app=$(mktemp -d)
cp .bazelversion "$app/"
: > "$app/BUILD.bazel"
cat > "$app/main.go" <<'G'
package main

import _ "github.com/google/cel-go/cel"

func main() {}
G
cat > "$app/MODULE.bazel" <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "rules_go", version = "0.64.0")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
use_repo(go_deps, "com_github_google_cel_go")
M
cd "$app"
go mod init example.com/app > /dev/null 2>&1
go get github.com/google/cel-go@v0.26.1 > /dev/null 2>&1
go mod tidy > /dev/null 2>&1
grep "cel-go v0.26.1" go.mod
go build -o /dev/null . || { echo "ERROR: go itself does not build it"; exit 1; }
app_build() {
  code=0
  bazel build $opts @com_github_google_cel_go//cel:go_default_library > run.log 2>&1 || code=$?
  tail -n 25 run.log
}
app_build
[ "$code" = 0 ] || { echo "ERROR: does not build on the base"; exit 1; }
echo "RESULT base: cel-go v0.26.1 builds"
git -C "$gazelle" apply "$patches/gazelle-cel-go.patch"
app_build
[ "$code" != 0 ] || { echo "ERROR: builds with the change, no regression"; exit 1; }
grep -q "could not embed templates/authoring.tmpl" run.log || { echo "ERROR: failed for another reason"; exit 1; }
echo "RESULT change: cel-go v0.26.1 fails, could not embed templates/authoring.tmpl"
