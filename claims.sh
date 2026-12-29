#!/bin/bash
# The cases of the review, on the base, the previous push and the new commit.
B=//tests/core/go_binary:hello_pie_bin
OUT=bazel-out/k8-fastbuild/bin
for rev in HEAD~2 HEAD~1 HEAD; do
  git checkout -q $rev -- go
  case $rev in HEAD~2) n=base ;; HEAD~1) n=previous ;; *) n=new ;; esac
  run() {
    name=$1; shift
    if bazel build "$@" $B > log 2>&1; then
      cp bazel-bin/tests/core/go_binary/hello_pie_bin_/hello_pie_bin "$RUNNER_TEMP/$n-$name"
      echo "$n $name: builds; $(readelf -d "$RUNNER_TEMP/$n-$name" | grep -oE 'R(UN)?PATH.*' | cut -c1-200)"
    else
      echo "$n $name: FAILS; $(grep -m2 -E '^panic|invalid flag|exec.go:|error:' log | tr '\n' ' ')"
    fi
  }
  run msan --repo_env=CC=clang --//go/config:msan --linkopt=-L$OUT/lib
  run build-id --linkopt=-Wl,--build-id --linkopt=-Wl,--build-id=sha1 --linkopt=-Lbazel-out/test
  run rpath --linkopt=-Wl,-rpath,$OUT/lib --linkopt=-Wl,-rpath,vendor/lib
done
for c in msan build-id rpath; do
  if cmp -s "$RUNNER_TEMP/base-$c" "$RUNNER_TEMP/new-$c"; then echo "$c: new binary identical to base"; else echo "$c: new binary differs from base"; fi
done
