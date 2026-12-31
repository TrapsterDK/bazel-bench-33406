# Whether two builds of a macOS binary give the same bytes. On Linux it is cross-compiled.
set -euo pipefail
log=$(mktemp)
target=//zig/tests/simple-binary:binary
case $RUNNER_OS in
  macOS) zig_cache=/var/tmp/zig-cache platform=() ;;
  Linux) zig_cache=/tmp/zig-cache platform=(--platforms=//probe:macos) ;;
esac

b() {
  local command=$1
  shift
  bazel "$command" --noannounce_rc --color=no --curses=no "$@"
}

result() { echo "RESULT $RUNNER_OS: $*"; }

mkdir probe
cat >probe/BUILD.bazel <<'EOF'
platform(
    name = "macos",
    constraint_values = [
        "@platforms//cpu:aarch64",
        "@platforms//os:macos",
    ],
)
EOF

new_build() {
  local output=$1
  shift
  b clean >"$log" 2>&1
  rm -rf "$zig_cache"
  b build ${platform[@]+"${platform[@]}"} "$@" $target >"$log" 2>&1 || { tail -n 60 "$log"; echo "WRONG: the build failed"; exit 1; }
  cp -f bazel-bin/zig/tests/simple-binary/binary "$output"
  chmod u+w "$output"
}

# compare <expected: same, differ or any> <flags>
compare() {
  local expected=$1 count found
  shift
  new_build first "$@"
  sleep 2
  new_build second "$@"
  file first
  count=$( (cmp -l first second 2>/dev/null || true) | wc -l | tr -d ' ')
  if cmp -s first second; then found=same; else found=differ; fi
  strings -a first | grep -E '_zcu\.o$|/execroot/|/_bazel' | sort -u | head -n 5 || true
  if [[ $RUNNER_OS == macOS ]]; then
    nm -ap first | grep -E ' (OSO|SO) ' || true
    nm -ap second | grep -E ' (OSO|SO) ' || true
    echo "function symbols: $(nm first | grep -c ' [tT] ' || true)"
  fi
  result "$*: $found, $count bytes differ, size $(wc -c <first | tr -d ' ')"
  [[ $expected == any || $expected == "$found" ]] || { echo "WRONG: expected $expected"; exit 1; }
}

compare differ --compilation_mode=opt
compare same --compilation_mode=opt --strip=always
compare same --compilation_mode=fastbuild
if [[ $RUNNER_OS == macOS ]]; then
  compare any --compilation_mode=opt --//zig/settings:use_cc_common_link
  compare any --compilation_mode=opt --//zig/settings:use_cc_common_link --linkopt=-Wl,-S

  # A dSYM of a zig_test, without another attribute.
  dsym=(--compilation_mode=dbg --//zig/settings:use_cc_common_link --apple_generate_dsym --output_groups=+dsyms)
  b build "${dsym[@]}" //zig/tests/simple-test:test >"$log" 2>&1 || { tail -n 60 "$log"; echo "WRONG: the dSYM build failed"; exit 1; }
  dwarf=$(find -L bazel-bin/zig/tests/simple-test/test.dSYM -type f -path '*DWARF*' | head -n 1)
  [[ -n $dwarf ]] || { echo "WRONG: no dSYM"; exit 1; }
  dwarfdump --debug-line "$dwarf" >"$log"
  grep -m 1 'main\.zig' "$log" || { echo "WRONG: no line of main.zig in the dSYM"; exit 1; }
  result "zig_test with use_cc_common_link and --apple_generate_dsym: a dSYM with the lines of main.zig"
fi
