# go-jsonnet with go_repository from use_repo_rule, and cel-go with go_deps.
set -eu
patches=$PWD/../bench/bazel-review
top=$(mktemp -d)
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
fail() { echo "ERROR: $*"; exit 1; }
for v in base pr fix; do
  cp -r "$PWD" "$top/$v"
  [ $v = base ] || git -C "$top/$v" apply "$patches/gazelle-2605-$v.patch"
done
export USE_BAZEL_VERSION=8.2.1

module() {
  cat <<X
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$top/$1")
bazel_dep(name = "rules_go", version = "0.64.0")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
X
}

# expect <variant> <what> <builds|error pattern> <targets>
expect() {
  variant=$1 what=$2 want=$3
  shift 3
  code=0
  bazel build $opts "$@" > run.log 2>&1 || code=$?
  tail -n 15 run.log
  bazel clean --noannounce_rc --expunge > /dev/null 2>&1
  if [ "$want" = builds ]; then
    [ $code = 0 ] || fail "$variant: $what does not build"
    echo "RESULT $variant: $what builds"
  else
    [ $code != 0 ] || fail "$variant: $what builds, expected a failure"
    grep -q "$want" run.log || fail "$variant: $what failed for another reason"
    echo "RESULT $variant: $what fails, $(grep -om1 "$want" run.log)"
  fi
}

jsonnet() {
  variant=$1 want=$2
  mkdir "$top/jsonnet-$1"
  cd "$top/jsonnet-$1"
  : > BUILD.bazel
  module "$1" > MODULE.bazel
  cat >> MODULE.bazel <<'X'
bazel_dep(name = "package_metadata", version = "0.0.5")
bazel_dep(name = "rules_cc", version = "0.2.16")
bazel_dep(name = "rules_license", version = "1.0.0")
# As in go-jsonnet's MODULE.bazel: its astgen package reads the standard library from here.
http_archive = use_repo_rule("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")
http_archive(
    name = "cpp_jsonnet",
    sha256 = "fd581628cbdd454e5ee927d96c51ea5040f2e4afc06598542c62d40bcb361e6a",
    strip_prefix = "jsonnet-v0.22.0",
    urls = ["https://github.com/google/jsonnet/releases/download/v0.22.0/jsonnet-v0.22.0.tar.gz"],
)
go_repository = use_repo_rule("@gazelle//:deps.bzl", "go_repository")
go_repository(
    name = "jsonnet",
    build_file_generation = "on",
    importpath = "github.com/google/go-jsonnet",
    sum = "h1:o0bOAIE+9SIfRZ7FXQPuta0mHLLE0AwbY/L5GTH5CH8=",
    version = "v0.22.0",
)
X
  # These have no MODULE.bazel, so Gazelle writes @io_bazel_rules_go: give them the visible name.
  for dep in "io_k8s_sigs_yaml sigs.k8s.io/yaml v1.4.0 h1:Mk1wCc2gy/F0THH0TAp1QYyJNzRm2KCLy3o5ASXVI5E=" \
    "org_golang_x_crypto golang.org/x/crypto v0.45.0 h1:jMBrvKuj23MTlT0bQEOBcAE0mjg8mK9RXFhRH6nyF3Q=" \
    "org_golang_x_sys golang.org/x/sys v0.38.0 h1:3yZWxaJjBmCWXqhN1qh02AkOnCQ1poK6oF+a7xWL6Gc="; do
    set -- $dep
    cat >> MODULE.bazel <<X
go_repository(
    name = "$1",
    importpath = "$2",
    patch_cmds = ["find . -name BUILD.bazel -exec sed -i s/@io_bazel_rules_go/@rules_go/ {} +"],
    sum = "$4",
    version = "$3",
)
X
  done
  expect "$variant" go-jsonnet "$want" @jsonnet//cmd/wasm:libjsonnet.wasm
}

cel() {
  mkdir "$top/cel-$1"
  cd "$top/cel-$1"
  : > BUILD.bazel
  cat > main.go <<'G'
package main

import (
	_ "github.com/google/cel-go/cel"
	_ "github.com/google/cel-go/test/proto3pb"
)

func main() {}
G
  go mod init example.com/app > /dev/null 2>&1
  go get github.com/google/cel-go@v0.30.0 > /dev/null 2>&1
  go mod tidy > /dev/null 2>&1
  module "$1" > MODULE.bazel
  cat >> MODULE.bazel <<'X'
bazel_dep(name = "cel-spec", version = "0.25.1")
go_deps = use_extension("@gazelle//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
go_deps.gazelle_override(
    path = "github.com/google/cel-go",
    build_file_generation = "on",
    directives = ["gazelle:go_naming_convention go_default_library"],
)
use_repo(go_deps, "com_github_google_cel_go")
X
  expect "$1" cel-go "$2" @com_github_google_cel_go//cel:go_default_library @com_github_google_cel_go//test/proto3pb:go_default_library
}

jsonnet base builds
jsonnet pr "No repository visible as '@io_bazel_rules_go'"
jsonnet fix builds
cel base "No repository visible as '@dev_cel_expr'"
cel pr builds
cel fix builds

unset USE_BAZEL_VERSION
cp "$top/fix/cmd/gazelle/integration_test.go" "$top/pr/cmd/gazelle/"
workspace="--noenable_bzlmod --enable_workspace"
name=TestGoRepositoryModeCallerModuleNames
cd "$top/pr"
code=0
bazel test $opts $workspace --test_output=all --test_arg=-test.v --test_filter="^$name\$" //cmd/gazelle:gazelle_test > "$top/t.log" 2>&1 || code=$?
[ $code = 3 ] && grep -q -- "--- FAIL: $name" "$top/t.log" || { tail -n 80 "$top/t.log"; fail "$name does not fail on the PR, exit code $code"; }
echo "RESULT pr: $name fails"
bazel shutdown
cd "$top/fix"
bazel test $opts $workspace --test_output=errors //cmd/gazelle:gazelle_test //config/... //internal/module/... //language/... //v2/... > "$top/t.log" 2>&1 || { tail -n 120 "$top/t.log"; fail "covering tests fail"; }
grep -Eq '^//cmd/gazelle:gazelle_test +.*PASSED' "$top/t.log" || fail "gazelle_test did not run"
echo "RESULT fix: covering tests pass, $(grep -Ec '^//.* PASSED' "$top/t.log") targets"
bazel shutdown
cd tests/bcr/go_mod
USE_BAZEL_VERSION=9.4.0 bazel test $opts --test_output=errors //... > "$top/t.log" 2>&1 || { tail -n 80 "$top/t.log"; fail "tests/bcr/go_mod fails"; }
echo "RESULT fix: tests/bcr/go_mod passes, $(grep -Ec '^(@.*)?//.* PASSED' "$top/t.log") targets"
echo "RESULT all done"
