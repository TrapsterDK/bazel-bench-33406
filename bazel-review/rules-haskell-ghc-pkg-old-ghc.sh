# The actions that call ghc-pkg with GHC 9.2.8, where bin/ghc-pkg is a script that runs lib/bin/ghc-pkg.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
shared=$(realpath ../bench/bazel-review/rules-haskell-only-inputs.sh)
setup rules-haskell-ghc-pkg-inputs
# The snapshots of the tests don't support this GHC. The tutorial only needs base.
cd ../tutorial
export USE_BAZEL_VERSION=7.6.0  # Its .bazeliskrc has a version that the rules do not support any more.
cat >> MODULE.bazel <<'M'
haskell_toolchains = use_extension("@rules_haskell//extensions:haskell_toolchains.bzl", "haskell_toolchains")
haskell_toolchains.bindists(
    dist = {"linux_amd64": "deb10"},
    version = "9.2.8",
)
M
flags="$flags --noenable_workspace"  # Its WORKSPACE has the default GHC.
only_flags=$flags
prefix='.*[~+]'
python=python3
package=lib
target=//lib:booleans
. "$shared"
bazel --version

result "only listed inputs, without the fix" "$(only_inputs "without the fix")" "HaskellPackageDatabaseDump, failed, output missing;HaskellRegisterPackage, failed, output missing;"
ghc=$(ls "$(bazel info $flags output_base 2> /dev/null)/external" | grep -E "${prefix}rules_haskell_ghc_linux_amd64\$")
result "version of GHC" "$("$(bazel info $flags output_base 2> /dev/null)/external/$ghc/bin/ghc" --numeric-version)" 9.2.8

# The docker sandbox copies the inputs into a container.
docker build --quiet --tag haskell-sandbox - <<'D'
FROM ubuntu:24.04
RUN apt-get update && apt-get install --yes --no-install-recommends g++ libc6-dev libgmp-dev python3 python3-dev
D
docker_flags="--experimental_enable_docker_sandbox --experimental_docker_image=haskell-sandbox --spawn_strategy=docker --verbose_failures"
bazel clean
must_fail "docker sandbox without the fix" 'lib/bin/ghc-pkg: (not found|No such file)' build $flags $docker_flags --keep_going //main:demorgan
failures base
with_fix
result "only listed inputs, with the fix" "$(only_inputs "with the fix")" "HaskellPackageDatabaseDump, exit 0, output written;HaskellRegisterPackage, exit 0, output written;"
bazel clean
must_pass "docker sandbox with the fix, action of ghc-pkg" build $flags $docker_flags --output_groups=package_databases --aspects=//lib:package_databases.bzl%package_databases $target
must_pass "docker sandbox with the fix, whole binary" build $flags $docker_flags //main:demorgan
grep -E 'processes?:|docker' "$temp/log" | head -5 | cut -c1-300 || true
rm lib/package_databases.bzl
run_bazel test $flags //...
tail -12 "$temp/log" | cut -c1-300
result "test of the tutorial with the fix" "exit $rc, $(sed -nE 's/^Executed ([0-9]+) out of ([0-9]+) tests?.*/\2 tests/p' "$temp/log")" "exit 0, 1 tests"
finish
