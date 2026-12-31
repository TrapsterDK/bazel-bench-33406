# The compiler wrappers of native sdist builds map machine paths out of the output.
NAME=rules-py-native-sdist-paths
. ../bench/bazel-review/rules-py-common.sh

# Builds the wheel of a real native sdist, which gets an assert of a Python header, in
# two output bases, so the action runs in two directories. Prints both hashes
# and what differs. Sets `same`.
# The header-path patch also adds the build tools to the group of that project.
# Without them the wheel can't be built.
wheel=(--@pypi_uv_sdist_native_build//dep_group=uv-sdist-native-build
  -- @sdist_build__uv_sdist_native_build__python_geohash__0_8_5//:whl)
compared=files
[ "$RUNNER_OS" != macOS ] || compared="header paths"
build_twice() {
  same=error
  local dir whl i=0 out=$RUNNER_TEMP/wheels
  rm -rf "$out"
  for dir in "$RUNNER_TEMP/one" "$RUNNER_TEMP/a-longer-directory"; do
    i=$((i + 1))
    mkdir -p "$out/$i"
    (cd e2e/cases && bazel --output_base="$dir" build "${flags[@]}" "${wheel[@]}") > "$log" 2>&1 || { tail -60 "$log" | cut -c1-600; return; }
    whl=$(cd e2e/cases && bazel --output_base="$dir" cquery "${flags[@]}" --output=files "${wheel[@]}" 2>/dev/null)
    find -L "$dir/execroot/_main/$whl" -name '*.whl' -exec unzip -q -d "$out/$i" {} \; || return
    (cd e2e/cases && bazel --output_base="$dir" shutdown)
  done
  [ -n "$(find "$out/1" -name '_geohash*')" ] || { echo "no extension in the wheel"; return; }
  if [ "$RUNNER_OS" = macOS ]; then
    # The linker also names the object files with debug info, which the change
    # leaves alone. Compare only the paths of the Python header.
    for i in 1 2; do
      find "$out/$i" -name '_geohash*' -exec strings -a {} \; | grep -oE '(/|@python).*tupleobject\.h' > "$out/$i.txt" || { same=error; echo "no header path in build $i"; return; }
    done
    if diff "$out/1.txt" "$out/2.txt"; then same=yes; else same=no; fi
  elif diff -r "$out/1" "$out/2"; then same=yes; else same=no; fi
  for i in 1 2; do
    echo "build $i:"
    (cd "$out/$i" && find . -name '_geohash*' -exec shasum -a 256 {} \; -exec strings -a {} \;) | grep -E '_geohash|tupleobject|execroot|sandbox' | cut -c1-300 | head -20
  done
}
expect_same() { # yes|no WHEN
  build_twice
  echo "RESULT $2, one native sdist built in two directories, same $compared: $same (want $1)"
  [ "$same" = "$1" ] || status=1
}

git apply "$patches/$NAME.header-path.patch" || exit 1
must_fail 'build_helper_test.*FAILED' . //uv/private/pep517_whl/tests:build_helper_test
expect_same no 'test only'
git apply "$patches/$NAME.fix.patch" || exit 1
must_pass . //uv/private/pep517_whl/...
expect_same yes 'with the fix'
must_pass e2e/cases //uv-build-graph/... //uv-sdist-mpicc/... //uv-sdist-fallback/...
if [ "$RUNNER_OS" = Linux ]; then
  # Imports the extension. The tests set no dep_group, so without the flag they
  # are incompatible and skipped. Naming them makes a skip an error.
  flags+=(--@pypi_uv_sdist_native_build//dep_group=uv-sdist-native-build)
  must_pass e2e/cases //uv-sdist-native-build:test //uv-sdist-native-build:venv_test
fi
finish
