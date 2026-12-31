# cel.dev/expr can come from the Bazel module cel-spec. Does cel-go v0.30.0 still build with each
# cel-spec version when Gazelle updates its BUILD files?
set -eu
patches=$PWD/../bench/bazel-review
gazelle=$PWD
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
versions="0.14.0 0.15.0 0.19.2 0.21.2 0.23.0 0.24.0 0.25.1 0.27.0"
cel=@com_github_google_cel_go//cel:go_default_library
app=$(mktemp -d)
cp .bazelversion "$app/"
cat > "$app/BUILD.bazel" < /dev/null
cat > "$app/main.go" <<'G'
package main

import _ "github.com/google/cel-go/cel"

func main() {}
G
cd "$app"
go mod init example.com/app > /dev/null 2>&1
go get github.com/google/cel-go@v0.30.0
go mod tidy
cat go.mod
go build -o /dev/null . || { echo "ERROR: go itself does not build it"; exit 1; }

# build <base|fix> <cel-spec version>: writes "ok" or "fails" to <state>-<version>
build() {
  cat > MODULE.bazel <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "rules_go", version = "0.59.0")
bazel_dep(name = "cel-spec", version = "$2")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
use_repo(go_deps, "com_github_google_cel_go")
M
  echo "=== $1, cel-spec $2"
  code=0
  bazel build $opts $cel > run.log 2>&1 || code=$?
  tail -n 25 run.log
  resolved=$(bazel mod graph $opts 2> /dev/null | grep -om1 'cel-spec@[0-9.]*' || true)
  [ "$resolved" = "cel-spec@$2" ] || { echo "ERROR: resolved '$resolved', not $2"; exit 1; }
  label=$(bazel query $opts "labels(deps, $cel)" 2> /dev/null | grep 'cel-spec[+~]*//:\|dev_cel_expr//:' | tr '\n' ' ' || true)
  if [ "$code" = 0 ]; then
    echo ok > "$1-$2"
    [ -n "$label" ] || { echo "ERROR: no dependency on cel.dev/expr found"; exit 1; }
    echo "RESULT $1: cel-spec $2 builds, cel.dev/expr is $label"
  else
    echo fails > "$1-$2"
    echo "RESULT $1: cel-spec $2 fails: $(grep -m1 'no such \|No repository\|not declared' run.log | cut -c1-500)"
  fi
}

for v in $versions; do build base $v; done
git -C "$gazelle" apply "$patches/gazelle-cel-go.patch"
for v in $versions; do build fix $v; done
bad=
for v in $versions; do
  echo "RESULT cel-spec $v: base $(cat "base-$v"), with the change $(cat "fix-$v")"
  if grep -q ok "base-$v" && ! grep -q ok "fix-$v"; then bad="$bad $v"; fi
done
[ -z "$bad" ] || { echo "ERROR: built before the change, not with it:$bad"; exit 1; }
grep -q ok fix-0.25.1 || { echo "ERROR: cel-spec 0.25.1 fails with the change"; exit 1; }
echo "RESULT nothing that builds on the base breaks"
