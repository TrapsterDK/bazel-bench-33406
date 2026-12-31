# cel.dev/expr can come from the Bazel module cel-spec, which cel-go's BUILD files call @dev_cel_expr.
# Up to v0.26.1, cel-go has no MODULE.bazel, so Gazelle writes the module's real repository name.
# Later ones have a MODULE.bazel, whose name for cel-spec Gazelle takes over: that still fails.
set -eu
patches=$PWD/../bench/bazel-review
gazelle=$PWD
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
cel=@com_github_google_cel_go//cel:go_default_library
app=$(mktemp -d)
cp .bazelversion "$app/"
: > "$app/BUILD.bazel"
cat > "$app/main.go" <<'G'
package main

import _ "github.com/google/cel-go/cel"

func main() {}
G
cd "$app"

# build <base|fix> <cel-go version> <cel-spec version> <builds|fails> <repository of cel.dev/expr>
build() {
  echo "=== $1, cel-go $2, cel-spec $3"
  rm -f go.mod go.sum
  go mod init example.com/app > /dev/null 2>&1
  go get "github.com/google/cel-go@$2" > /dev/null 2>&1
  go mod tidy > /dev/null 2>&1
  grep "cel-go\|cel.dev" go.mod
  go build -o /dev/null . || { echo "ERROR: go itself does not build it"; exit 1; }
  cat > MODULE.bazel <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "rules_go", version = "0.64.0")
bazel_dep(name = "cel-spec", version = "$3")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
use_repo(go_deps, "com_github_google_cel_go")
M
  resolved=$(bazel mod graph $opts 2> /dev/null | grep -om1 'cel-spec@[0-9.]*' || true)
  [ "$resolved" = "cel-spec@$3" ] || { echo "ERROR: resolved '$resolved', not $3"; exit 1; }
  code=0
  bazel build $opts $cel > run.log 2>&1 || code=$?
  tail -n 25 run.log
  if [ "$4" = fails ]; then
    [ "$code" != 0 ] || { echo "ERROR: builds, expected a failure"; exit 1; }
    grep -q "No repository visible as '@dev_cel_expr'" run.log || { echo "ERROR: failed for another reason"; exit 1; }
    echo "RESULT $1: cel-go $2 with cel-spec $3 fails, no repository visible as @dev_cel_expr"
    return
  fi
  [ "$code" = 0 ] || { echo "ERROR: does not build"; exit 1; }
  label=$(bazel query $opts "labels(deps, $cel)" 2> /dev/null | grep -E "$5//:" || true)
  [ -n "$label" ] || { echo "ERROR: cel.dev/expr does not come from $5"; exit 1; }
  echo "RESULT $1: cel-go $2 with cel-spec $3 builds, cel.dev/expr is $label"
}

# cel-spec 0.14.0 is another Go module, so go_deps declares @dev_cel_expr itself.
build base v0.30.0 0.14.0 builds dev_cel_expr
build base v0.30.0 0.25.1 fails
build base v0.26.1 0.24.0 fails
build base v0.26.1 0.25.1 fails
git -C "$gazelle" apply "$patches/gazelle-cel-go.patch"
build fix v0.30.0 0.14.0 builds dev_cel_expr
build fix v0.30.0 0.25.1 fails
build fix v0.26.1 0.24.0 builds 'cel-spec[+~]'
build fix v0.26.1 0.25.1 builds 'cel-spec[+~]'
