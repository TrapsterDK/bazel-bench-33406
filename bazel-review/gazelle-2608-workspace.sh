# go_repository declared in WORKSPACE, with Bzlmod on too: the package metadata rules must follow MODULE.bazel.
set -eu
patches=$PWD/../bench/bazel-review
top=$(mktemp -d)
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
fail() { echo "ERROR: $*"; exit 1; }
for v in base pr fix; do
  cp -r "$PWD" "$top/$v"
  [ $v = base ] || git -C "$top/$v" apply "$patches/gazelle-2608-$v.patch"
done

# workspace <variant> <bazel> <follows|stays>
workspace() {
  app=$top/app-$1-$2
  mkdir "$app"
  cd "$app"
  : > BUILD.bazel
  cat > WORKSPACE <<X
workspace(name = "repro")
load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")
http_archive(
    name = "io_bazel_rules_go",
    sha256 = "68af54cb97fbdee5e5e8fe8d210d15a518f9d62abfd71620c3eaff3b26a5ff86",
    urls = ["https://github.com/bazel-contrib/rules_go/releases/download/v0.59.0/rules_go-v0.59.0.zip"],
)
local_repository(name = "bazel_gazelle", path = "$top/$1")
load("@io_bazel_rules_go//go:deps.bzl", "go_register_toolchains", "go_rules_dependencies")
go_rules_dependencies()
go_register_toolchains(version = "1.26.11")
load("@bazel_gazelle//:deps.bzl", "gazelle_dependencies", "go_repository")
gazelle_dependencies()
go_repository(
    name = "com_github_pkg_errors",
    importpath = "github.com/pkg/errors",
    sum = "h1:iURUrRGxPUNPdy5/HRSm+Yj6okJ6UtLINN0Q9M4+h3I=",
    version = "v0.8.1",
)
X
  flags="$opts --enable_workspace --enable_bzlmod --check_direct_dependencies=off --lockfile_mode=off"
  export USE_BAZEL_VERSION=$2
  files="buildfiles(@com_github_pkg_errors//_gazelle_generated:all)"
  : > MODULE.bazel
  if [ "$2" = 8.2.1 ]; then echo 'bazel_dep(name = "supply_chain_tools", version = "0.0.4")' > MODULE.bazel; fi
  bazel query $flags --consistent_labels "$files" > before.log 2> err.log || { tail -n 40 err.log; fail "$1 $2: first query"; }
  grep -q "^@@package_metadata//" before.log || { cat before.log; fail "$1 $2: not from WORKSPACE at first"; }
  echo 'bazel_dep(name = "package_metadata", version = "0.0.13")' >> MODULE.bazel
  bazel query $flags --consistent_labels "$files" > after.log 2> err.log || { tail -n 40 err.log; fail "$1 $2: second query"; }
  got=stays
  if grep -Eq "^@@package_metadata[+~]" after.log; then got=follows; fi
  echo "RESULT $1, Bazel $2: cached repository $got"
  [ $got = "$3" ] || { cat after.log; fail "expected $3"; }
  if [ "$2" = 8.2.1 ]; then
    bazel build $flags @com_github_pkg_errors//:errors --output_groups=metadata \
      --aspects=@supply_chain_tools//gather_metadata:gather_metadata.bzl%gather_metadata_info_and_write > build.log 2>&1 || { tail -n 40 build.log; fail "$1 $2: aspect"; }
    nodes=$(jq -c '[.nodes[].label]' bazel-bin/external/com_github_pkg_errors/errors_metadata_info.json)
    echo "RESULT $1, Bazel $2: aspect nodes $nodes"
    if [ "$3" = follows ]; then [ "$nodes" != "[]" ]; else [ "$nodes" = "[]" ]; fi || fail "unexpected nodes"
  fi
  bazel shutdown
}
for bazel in 7.7.3 8.2.1 8.9.0; do
  workspace base $bazel follows
  workspace pr $bazel stays
  workspace fix $bazel follows
done

# The new test fails on the PR as it was, and passes with the fix, as does the rest of bazel_test.
unset USE_BAZEL_VERSION
name=TestPackageMetadataFollowsModuleFile
cp "$top/fix/internal/go_repository_test.go" "$top/pr/internal/"
cd "$top/pr"
code=0
bazel test $opts --noenable_bzlmod --enable_workspace --test_output=all --test_arg=-test.v --test_filter="^$name\$" //internal:bazel_test > "$top/t.log" 2>&1 || code=$?
[ $code = 3 ] && grep -q -- "--- FAIL: $name/module" "$top/t.log" && grep -q -- "--- PASS: $name/workspace" "$top/t.log" || { tail -n 80 "$top/t.log"; fail "$name does not fail on the PR, exit code $code"; }
echo "RESULT pr: $name/module fails, $name/workspace passes"
bazel shutdown
cd "$top/fix"
bazel test $opts --noenable_bzlmod --enable_workspace --test_output=all --test_arg=-test.v //internal:bazel_test > "$top/t.log" 2>&1 || { tail -n 120 "$top/t.log"; fail "bazel_test fails with the fix"; }
grep -q -- "--- PASS: $name" "$top/t.log" || fail "$name did not run"
echo "RESULT fix: //internal:bazel_test passes, with $name"
bazel shutdown

for bazel in 7.7.3 8.9.0 9.4.0; do
  cd "$top/fix/tests/bcr/go_mod"
  USE_BAZEL_VERSION=$bazel bazel test $opts --test_output=all --test_arg=-test.v @test_dep//:test > "$top/t.log" 2>&1 || { tail -n 80 "$top/t.log"; fail "test_dep fails on $bazel"; }
  grep -q -- "--- PASS: TestGoRepository" "$top/t.log" || fail "TestGoRepository did not run"
  echo "RESULT fix, Bazel $bazel: TestGoRepository passes"
  USE_BAZEL_VERSION=$bazel bazel shutdown
done
echo "RESULT all done"
