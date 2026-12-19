#!/usr/bin/env bash
# proof.sh <root> <main|fix>: makes <root>/pkg and <root>/tar, which take the SDK from the pkg and from a tar.xz.
set -euxo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"; root=$1; cd "$root"
git init -q pkg; cd pkg; git config core.autocrlf false
git fetch -q --depth 1 https://github.com/hermeticbuild/hermetic-llvm 2ebfff53b2c5bf78c82d209b79f9ff4e855b665a
git checkout -q FETCH_HEAD
git apply --whitespace=nowarn "$here/improved.patch"
if [ "$2" = main ]; then
  # The new tests with the old rules. The old rule gets the attribute, without an effect.
  git checkout -q FETCH_HEAD -- http_pkg_archive.bzl http_bsdtar_archive.bzl
  perl -pi -e 's/^(    "bsdtar_extra_args": attr.*)$/$1\n    "replace_symlinks": attr.bool(),/' http_bsdtar_archive.bzl
fi
# The tests are for Linux hosts only because this repo's CI runs //tests/... there.
perl -ni -e 'print unless /target_compatible_with/' tests/macos_sdk/BUILD.bazel
case $(uname) in MINGW*|MSYS*)
  # bash and the runfiles would also have to pass on the non-ASCII name; test.ps1 prints what was extracted.
  perl -ni -e "print unless /(link|file) \\xc3\\xa9/" tests/macos_sdk/BUILD.bazel ;;
esac
cp -r "$here/proof" proof
git status --short
cd ..
rm -rf pkg/e2e pkg/examples  # They have symlinks, which cp can't copy on Windows.
cp -r pkg tar
# http_bsdtar_archive links this file of ours into the SDK, also without the fix. It isn't from the archive.
perl -pi -e 's/-type l\)/-type l ! -name BUILD.bazel)/' tar/tests/macos_sdk/symlinks_test.sh
grep 'type l' tar/tests/macos_sdk/symlinks_test.sh
python3 "$here/sdk_tar.py" "$root" || python "$here/sdk_tar.py" "$root"
