# libexpat 2.11.0 from the registry checkout builds, passes its tests and exports its licence.
set -eu
registry=$PWD
app=$(mktemp -d)
cat > "$app/MODULE.bazel" <<'M'
module(name = "app")
bazel_dep(name = "libexpat", version = "2.11.0")
M
printf 'filegroup(name = "licence", srcs = ["@libexpat//:COPYING"])\n' > "$app/BUILD.bazel"
echo 8.4.2 > "$app/.bazelversion"
opts="--registry=file://$registry --color=no --curses=no --lockfile_mode=off"
cd "$app"
if bazel build $opts @libexpat > base.log 2>&1; then echo "ERROR: 2.11.0 is there without the change"; exit 1; fi
tail -n 5 base.log
grep -q "libexpat@2.11.0" base.log || { echo "ERROR: failed for another reason"; exit 1; }
echo "RESULT base: no libexpat@2.11.0"
(cd "$registry" && git apply ../bench/bazel-review/bcr-libexpat.patch)
bazel build $opts @libexpat //:licence
bazel test $opts --copt=-DXML_TESTING --test_output=all @libexpat//:expat_tests > test.log 2>&1 || { tail -n 60 test.log; exit 1; }
grep -E "Expat version: expat_2.11.0|100%: Checks: [1-9][0-9]+, Failed: 0" test.log
[ "$(grep -Ec '100%: Checks: [1-9][0-9]+, Failed: 0' test.log)" -ge 1 ] || { echo "ERROR: no checks ran"; exit 1; }
echo "RESULT change: libexpat 2.11.0 builds and its tests pass"
