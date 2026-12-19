#!/usr/bin/env bash
# Makes the source trees $1/{old,pr1081,new,dx} and the tar.xz variants in $1/{old,new}-tar.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$1; mkdir -p "$root"; cd "$root"
git init -q src; cd src; git config core.autocrlf false
git fetch -q --depth 1 https://github.com/hermeticbuild/hermetic-llvm 2ebfff53b2c5bf78c82d209b79f9ff4e855b665a
for v in old pr1081 new dx; do
  git worktree add -q --detach "../$v" FETCH_HEAD
  # The patches come through a checkout, which must not change their line ends.
  case $v in
    pr1081) git -C "../$v" apply --whitespace=nowarn "$here/pr1081.patch" ;;
    new) git -C "../$v" apply --whitespace=nowarn "$here/improved.patch" ;;
    dx) git -C "../$v" apply --whitespace=nowarn "$here/rules_dx.patch" ;;
  esac
  git -C "../$v" diff --stat
done
