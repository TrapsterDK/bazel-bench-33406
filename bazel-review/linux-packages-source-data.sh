# Disk and downloads of a project with a committed lock file, before and after the change.
set -eu
patches=$PWD/../bench/bazel-review
base=$PWD
log=$PWD/../round.log
trap '[ $? = 0 ] || tail -n 100 "$log"' EXIT
flags="--noannounce_rc --color=no --curses=no"

git worktree add -q --detach ../changed HEAD
cd ../changed
changed=$PWD
git apply "$patches/linux-packages-source-data-test.patch"
for version in 7.7.1 9.x; do
  code=0
  USE_BAZEL_VERSION=$version bazel test $flags --test_output=errors //apt/tests/... > "$log" 2>&1 || code=$?
  [ "$code" != 0 ] || { echo "ERROR: the new test passes without the fix"; exit 1; }
  grep -Eq '^//apt/tests:package_download/source_data +.*FAILED' "$log" || { echo "ERROR: failed for another reason"; exit 1; }
  [ "$(grep -Ec '^//.* FAILED' "$log")" = 1 ] || { echo "ERROR: other tests fail too"; exit 1; }
  echo "RESULT test only, Bazel $version: package_download/source_data fails"
done

git apply "$patches/linux-packages-source-data-fix.patch"
for version in 7.7.1 9.x; do
  USE_BAZEL_VERSION=$version bazel test $flags --test_output=errors //apt/tests/... > "$log" 2>&1
  grep -Eq '^//apt/tests:package_download/source_data +.*PASSED' "$log" || { echo "ERROR: the new test did not run"; exit 1; }
  echo "RESULT fix, Bazel $version: $(grep -Ec '^//.* PASSED' "$log") tests of //apt/tests pass"
done

# One package from one Ubuntu release, with the first tag and the lock file of e2e/smoke.
for name in base changed; do
  project=$base/../project-$name
  mkdir "$project"
  cp "$base/e2e/smoke/focal.lock.json" "$project/"
  touch "$project/BUILD.bazel"
  cat > "$project/MODULE.bazel" <<EOF
bazel_dep(name = "bazel_linux_packages", version = "0.0.0")
local_path_override(module_name = "bazel_linux_packages", path = "$base/../$([ $name = base ] && basename "$base" || echo changed)")

apt = use_extension("@bazel_linux_packages//apt:extensions.bzl", "apt")
apt.ubuntu(
    name = "busybox",
    architectures = ["amd64", "arm64"],
    lockfile = "//:focal.lock.json",
    packages = ["busybox"],
    suites = ["focal"],
)
use_repo(apt, "busybox_amd64", "busybox_arm64")
EOF
done

mb() {
  awk '{ s += $1 } END { printf "%.1f", s / 1000000 }'
}

measure() {
  local label=$1 name=$2 downloads=$base/../downloads contents=$base/../contents
  shift 2
  # Bazel 9 keeps extracted repositories in the contents cache.
  local fetch="$flags --lockfile_mode=off --repository_cache=$downloads"
  [ $version = 7.7.1 ] || fetch="$fetch --repo_contents_cache=$contents"
  bazel clean $flags --expunge > "$log" 2>&1
  rm -rf "$downloads" "$contents"
  mkdir "$downloads" "$contents"
  bazel "$1" $fetch "${@:2}" > "$log" 2>&1
  if grep -q 'need to be' "$log"; then echo "ERROR: the lock file is not accepted"; exit 1; fi
  local external files lists
  external=$(bazel info $flags output_base 2> /dev/null)/external
  files=$(find "$external/" "$contents" -type f -path '*/binary-*/Packages*' -o -type f -path '*/main/*/Packages*' | wc -l)
  lists=$(find "$external/" "$contents" -type f -path '*/main/*/Packages*' -printf '%s\n' | mb)
  if [ $name = base ]; then
    [ "$files" != 0 ] || { echo "ERROR: the base did not fetch the package indices"; exit 1; }
  else
    [ "$files" = 0 ] || { echo "ERROR: the package indices are still fetched"; exit 1; }
  fi
  echo "RESULT $label, Bazel $version, $name: index files=$files index MB=$lists repositories MB=$(find "$external/" "$contents" -type f -printf '%s\n' | mb) downloads MB=$(find "$downloads" -type f -printf '%s\n' | mb)"
}

for version in 7.7.1 9.x; do
  export USE_BAZEL_VERSION=$version
  for name in base changed; do
    cd "$base/../project-$name"
    measure "one package" $name build @busybox_amd64//:bin/busybox @busybox_arm64//:bin/busybox
    cp -L "$(bazel info $flags output_base 2> /dev/null)"/external/*busybox_amd64/bin/busybox "$base/../busybox-$name-$version"
    bazel clean $flags --expunge > "$log" 2>&1
  done
  cmp "$base/../busybox-base-$version" "$base/../busybox-changed-$version"

  for name in base changed; do
    tree=$base
    [ $name = base ] || tree=$changed
    cd "$tree/e2e/smoke"
    measure e2e/smoke $name test --test_output=errors //...
    grep -Eq '^//:manifest_amd64 +.*PASSED' "$log" || { echo "ERROR: e2e/smoke did not run"; exit 1; }
    echo "RESULT e2e/smoke, Bazel $version, $name: $(grep -Ec '^//.* PASSED' "$log") tests pass"
    bazel clean $flags --expunge > "$log" 2>&1
  done

  cd "$base/../project-changed"
  cp MODULE.bazel ../MODULE.saved
  sed -i 's/suites = \["focal"\]/suites = ["focal", "focal-updates"]/' MODULE.bazel
  bazel build $flags --lockfile_mode=off @busybox_amd64//:bin/busybox > "$log" 2>&1 || true
  grep -q 'Lockfiles need to be recreated' "$log" || { echo "ERROR: a stale lock file is not reported"; exit 1; }
  cp ../MODULE.saved MODULE.bazel
  bazel clean $flags --expunge > "$log" 2>&1
  echo "RESULT fix, Bazel $version: a changed suite still asks to recreate the lock file"
done

# Sources in other folders use the same path.
cd "$changed/e2e/toolchains"
USE_BAZEL_VERSION=9.x bazel test $flags --test_output=errors //... > "$log" 2>&1
grep -Eq '^//.* PASSED' "$log" || { echo "ERROR: e2e/toolchains ran no test"; exit 1; }
echo "RESULT fix: e2e/toolchains passes, $(grep -Ec '^//.* PASSED' "$log") tests"
