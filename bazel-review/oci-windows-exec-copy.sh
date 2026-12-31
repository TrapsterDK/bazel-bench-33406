# rules_oci #930 at 8bc7f21031d786148409d679670fcc37671e1fe1.
# windows-exec-copy.stack.patch holds oci/private of #937, #917, #922 and #919, which
# images without a base, layers, bases and indexes need on Windows.
# On Windows the whole script runs without the privilege to create symlinks.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
windows=
if [[ ${RUNNER_OS:-} == Windows ]]; then
  windows=1
  if [[ -z ${NO_SYMLINKS:-} ]]; then
    export NO_SYMLINKS=1
    exec pwsh -NoLogo -NoProfile -NonInteractive -File "$(cygpath -w "$here/oci/without_symlinks.ps1")" \
      "$(cygpath -w "$BASH")" "$(cygpath -m "$here/$(basename "$0")")"
  fi
  here=$(cygpath -m "$here")
fi
# The workflow turns path conversion off, and the native jq cannot open /d/a/...
root=$PWD
if [[ -n $windows ]]; then root=$(cygpath -m "$root"); fi
log=$(mktemp)
startup=()
if [[ -n $windows ]]; then startup=(--output_base=D:/b); fi
if [[ -n ${OUTPUT_BASE:-} ]]; then startup=(--output_base="$OUTPUT_BASE"); fi

b() {
  local command=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc "$@"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 150 "$log"; echo "RESULT: WRONG: failed"; exit 1; }
  tail -n 6 "$log"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "RESULT: WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 150 "$log"; echo "RESULT: WRONG: other failure"; exit 1; }
}

make_tar() {
  mkdir -p content
  echo "$1" >"content/$1.txt"
  tar --format=ustar --mtime=@0 --owner=0 --group=0 --numeric-owner --mode=644 -C content -cf "copied/$1.tar" "$1.txt"
}

use() {
  cd "$root"
  git reset -q --hard
  git clean -qfd
  for patch in "$@"; do git apply "$here/oci/$patch.patch"; done
  mkdir copied
  make_tar one
  make_tar two
  cp copied/one.tar copied/one_again.tar
  cp copied/two.tar copied/two_again.tar
  cat >copied/BUILD.bazel <<'END'
load("//oci:defs.bzl", "oci_image", "oci_image_index")

oci_image(
    name = "base",
    architecture = "amd64",
    os = "linux",
    tars = ["one.tar"],
)

oci_image(
    name = "derived",
    base = ":base",
    tars = ["two.tar"],
)

oci_image(
    name = "unchanged",
    base = ":base",
)

oci_image(
    name = "repeated",
    base = ":base",
    tars = [
        "one_again.tar",
        "two.tar",
        "two_again.tar",
    ],
)

oci_image_index(
    name = "index",
    images = [
        ":derived",
        ":repeated",
    ],
)
END
  echo "=== $*"
}

read_json() { jq -r "$1" "$2" | tr -d '\r'; }

# Every blob has the content that its name says.
check_blobs() {
  local blob
  for blob in "$1"/blobs/sha256/*; do
    if [[ -n $windows && -L $blob ]]; then echo "symlink: $blob"; return 1; fi
    [[ $(sha256sum <"$blob" | cut -d ' ' -f 1) == "${blob##*/}" ]] || { echo "wrong content: $blob"; return 1; }
  done
}

check_image() {
  local dir=bazel-bin/copied/$1 layers=$2 manifest digest
  check_blobs "$dir" || return 1
  manifest=$(read_json '.manifests[0].digest' "$dir/index.json")
  for digest in $(read_json '.config.digest, .layers[].digest' "$dir/blobs/sha256/${manifest#sha256:}"); do
    [[ -e $dir/blobs/sha256/${digest#sha256:} ]] || { echo "missing $digest"; return 1; }
  done
  [[ $(read_json '.layers | length' "$dir/blobs/sha256/${manifest#sha256:}") == "$layers" ]] || { echo "wrong number of layers"; return 1; }
  echo "$1 $manifest, $layers layers"
}

check_index() {
  local dir=bazel-bin/copied/index list
  check_blobs "$dir" || return 1
  list=$(read_json '.manifests[0].digest' "$dir/index.json")
  [[ $(read_json '.manifests | length' "$dir/blobs/sha256/${list#sha256:}") == 2 ]] || { echo "wrong number of images"; return 1; }
  echo "index $list"
}

# Runs the built script of //copied:unchanged again, in copy mode, and checks which
# command copied each blob.
check_commands() {
  local base_dir manifest config layer execroot traced=$root/traced
  local base=$root/bazel-bin/copied/base
  manifest=$(read_json '.manifests[0].digest' "$base/index.json")
  config=$(read_json '.config.digest' "$base/blobs/sha256/${manifest#sha256:}")
  layer=$(read_json '.layers[0].digest' "$base/blobs/sha256/${manifest#sha256:}")
  base_dir=$(b cquery --output=files //copied:base 2>/dev/null | tr -d '\r')
  execroot=$(b info execution_root 2>/dev/null | tr -d '\r')
  mkdir -p "$traced"
  sed -e 's#^readonly OUTPUT=.*#readonly OUTPUT="traced_image"#' \
    -e 's#^readonly USE_TREEARTIFACT_SYMLINKS=.*#readonly USE_TREEARTIFACT_SYMLINKS="0"#' \
    "$root/bazel-bin/copied/image_unchanged.sh" >"$traced/image.sh"
  (cd "$execroot" && mkdir -p traced_image && "${BAZEL_SH:-bash}" -x "$traced/image.sh" "--from=$base_dir") >"$traced/log" 2>&1 || { tail -n 60 "$traced/log"; return 1; }
  grep -E "coreutils cp .*${layer#sha256:}" "$traced/log" || { echo "the layer was not copied with cp"; return 1; }
  grep -E "coreutils cat .*${manifest#sha256:}" "$traced/log" || { echo "the manifest was not copied with cat"; return 1; }
  grep -E "coreutils cat .*${config#sha256:}" "$traced/log" || { echo "the config was not copied with cat"; return 1; }
}

targets=(//copied:base //copied:derived //copied:unchanged //copied:repeated //copied:index)

if [[ -n $windows ]]; then
  use windows-exec-copy.stack
  must_fail 'required privilege is not held' b build //copied:base
fi

use windows-exec-copy.stack windows-exec-copy
must_pass b build "${targets[@]}"
must_pass check_image base 1
must_pass check_image derived 2
must_pass check_image unchanged 1
must_pass check_image repeated 4
must_pass check_index
must_pass check_commands
must_pass b test --build_tests_only --test_output=errors //oci/tests:windows_copy_test //examples/copied_blobs/...
grep -E 'windows_copy_test +(\(cached\) +)?PASSED' "$log" || { cat "$log"; echo "RESULT: WRONG: not run"; exit 1; }
if [[ -n $windows ]]; then
  grep -E 'copied_blobs_test +SKIPPED' "$log" || { cat "$log"; echo "RESULT: WRONG: not skipped"; exit 1; }
else
  grep -E 'copied_blobs_test +(\(cached\) +)?PASSED' "$log" || { cat "$log"; echo "RESULT: WRONG: not run"; exit 1; }
fi

echo "=== image.sh with cp for every blob of the base"
sed -i 's#coreutils cat "$blob" >"\(.*\)"$#coreutils cp --no-preserve=mode "$blob" "\1"#' oci/private/image.sh
[[ $(grep -c 'coreutils cp --no-preserve=mode "$blob"' oci/private/image.sh) == 2 ]] || { echo "RESULT: WRONG: not changed"; exit 1; }
if [[ -n $windows ]]; then
  # image.sh hides the errors of regctl.
  sed -i 's# 2>/dev/null##g' oci/private/image.sh
  must_fail 'failed to write blob' b build //copied:unchanged
else
  must_fail 'regctl cannot replace this copy' b test --test_output=errors //examples/copied_blobs:copied_blobs_test
fi

use windows-exec-copy.stack windows-exec-copy
git apply -R --include=oci/private/image.bzl "$here/oci/windows-exec-copy.patch"
echo "=== image.bzl without the change"
must_fail 'windows_copy_test +FAILED in' b test --test_output=errors //oci/tests:windows_copy_test
echo "RESULT: ok"
