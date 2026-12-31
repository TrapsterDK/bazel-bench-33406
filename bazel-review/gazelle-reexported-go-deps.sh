# What fails when a module exports Gazelle's go_deps from its own .bzl file. Only shows the errors.
set -eu
gazelle=$PWD
patches=$PWD/../bench/bazel-review
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
export USE_BAZEL_VERSION=9.4.0
git apply "$patches/gazelle-package-info-labels-fix.patch"
root=$(mktemp -d)
mkdir "$root/hub" "$root/app"

cat > "$root/hub/extensions.bzl" <<'B'
load("@gazelle//:extensions.bzl", _go_deps = "go_deps")

go_deps = _go_deps
B
: > "$root/hub/BUILD.bazel"
# hub <deps with the names to use>
hub() {
  { echo 'module(name = "hub")'; echo 'bazel_dep(name = "gazelle", version = "")'; printf '%s\n' "$@"; } > "$root/hub/MODULE.bazel"
}
app_module() {
  cat <<M
module(name = "app")
bazel_dep(name = "gazelle", version = "")
local_path_override(module_name = "gazelle", path = "$gazelle")
bazel_dep(name = "hub", version = "")
local_path_override(module_name = "hub", path = "../hub")
bazel_dep(name = "protobuf", version = "33.0")
bazel_dep(name = "rules_go", version = "0.64.0")
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.download(version = "1.27.5")
go_deps = use_extension("$1//:extensions.bzl", "go_deps")
go_deps.from_file(go_mod = "//:go.mod")
use_repo(go_deps, "com_github_pkg_errors", "org_golang_google_protobuf"$2)
M
}
cd "$root/app"
cat > go.mod <<'G'
module example.com/app

go 1.25.0
G
cat > tools.go <<'G'
//go:build tools

package tools

import (
	_ "github.com/bazelbuild/rules_go/go/runfiles"
	_ "github.com/pkg/errors"
	_ "google.golang.org/protobuf/proto"
)
G
go get github.com/bazelbuild/rules_go@v0.64.0 github.com/pkg/errors@v0.9.1 google.golang.org/protobuf@v1.36.10 > /dev/null 2>&1
go mod tidy > /dev/null 2>&1
cat go.mod
cat > foo.proto <<'P'
syntax = "proto3";

package foo;

option go_package = "example.com/app/foo";

message Foo {}
P
cat > proto.go <<'G'
package main

import (
	"example.com/app/foo"
	"google.golang.org/protobuf/proto"
)

func main() {
	if _, err := proto.Marshal(&foo.Foo{}); err != nil {
		panic(err)
	}
}
G
cat > runfiles.go <<'G'
package main

import _ "github.com/bazelbuild/rules_go/go/runfiles"

func main() {}
G
app_build_file() {
  cat <<B
load("@protobuf//bazel:proto_library.bzl", "proto_library")
load("@rules_go//go:def.bzl", "go_binary")
load("@rules_go//proto:def.bzl", "go_proto_library")

proto_library(name = "foo_proto", srcs = ["foo.proto"])

go_proto_library(name = "foo_go_proto", importpath = "example.com/app/foo", proto = ":foo_proto")

go_binary(name = "proto", srcs = ["proto.go"], deps = [":foo_go_proto", "@org_golang_google_protobuf//proto"])

go_binary(name = "runfiles", srcs = ["runfiles.go"], deps = ["$1"])
B
}

# attempt <title> <target>: prints the first errors, leaves the exit code in $code
attempt() {
  code=0
  bazel build $opts "$2" > "$root/run.log" 2>&1 || code=$?
  tail -n 25 "$root/run.log"
  if [ "$code" = 0 ]; then
    echo "RESULT $1: $2 builds"
  else
    echo "RESULT $1: $2 fails, $(grep -Eom1 "No repository visible as '@[a-z_]*'|package conflict error.*|.*mandatory providers.*|.*[Nn]o matching toolchains.*" "$root/run.log" || echo "see the log above")"
  fi
}

# With go_deps from Gazelle, all of it builds.
hub
app_module @gazelle "" > MODULE.bazel
app_build_file @rules_go//go/runfiles > BUILD.bazel
for target in @com_github_pkg_errors//:errors //:proto //:runfiles; do
  attempt "go_deps of Gazelle" "$target"
  [ "$code" = 0 ] || { echo "ERROR: the control does not build"; exit 1; }
done

app_module @hub ', "com_github_bazelbuild_rules_go"' > MODULE.bazel
app_build_file @com_github_bazelbuild_rules_go//go/runfiles > BUILD.bazel
hub 'bazel_dep(name = "rules_go", version = "0.64.0")'
attempt "exported, rules_go under another name" @com_github_pkg_errors//:errors
[ "$code" != 0 ] && grep -q "No repository visible as '@io_bazel_rules_go'" "$root/run.log" || { echo "ERROR: expected @io_bazel_rules_go to be unknown"; exit 1; }

hub 'bazel_dep(name = "rules_go", version = "0.64.0", repo_name = "io_bazel_rules_go")' \
  'bazel_dep(name = "protobuf", version = "33.0", repo_name = "com_google_protobuf")' \
  'bazel_dep(name = "bazel_features", version = "1.27.0")' \
  'bazel_dep(name = "bazel_skylib", version = "1.8.1")' \
  'bazel_dep(name = "platforms", version = "1.1.0")' \
  'bazel_dep(name = "rules_cc", version = "0.2.4")' \
  'bazel_dep(name = "rules_shell", version = "0.6.1")'
attempt "exported, same names as Gazelle" @com_github_pkg_errors//:errors
[ "$code" = 0 ] || { echo "ERROR: expected a pass"; exit 1; }
attempt "exported, same names as Gazelle" //:proto
[ "$code" != 0 ] && grep -q "package conflict error" "$root/run.log" || { echo "ERROR: expected a package conflict"; exit 1; }
attempt "exported, same names as Gazelle" //:runfiles
[ "$code" != 0 ] || { echo "ERROR: expected a failure"; exit 1; }
