#!/bin/bash
# Runs tests/sanitizers/fuzz_mixin.d with the LDC release, with ldc/libfuzzer.di of the branch and before the change.
set -euo pipefail
patch=$1; v=1.43.0
case "$RUNNER_OS-$RUNNER_ARCH" in
  Linux-X64) a=ldc2-$v-linux-x86_64.tar.xz ;;
  macOS-*) a=ldc2-$v-osx-universal.tar.xz ;;
  Windows-X64) a=ldc2-$v-windows-x64.7z ;;
esac
u=https://github.com/ldc-developers/ldc/releases/download/v$v
mkdir dl; curl -fsSL --retry 5 -o "dl/$a" "$u/$a"; curl -fsSL --retry 5 -o dl/sums "$u/ldc2-$v.sha256sums.txt"
want=$(grep "$a\$" dl/sums | cut -d' ' -f1)
got=$( (sha256sum "dl/$a" 2>/dev/null || shasum -a 256 "dl/$a") | cut -d' ' -f1); [ "$want" = "$got" ] || { echo "checksum"; exit 1; }
case "$a" in *.7z) 7z x -odl "dl/$a" >/dev/null ;; *) tar -xJf "dl/$a" -C dl ;; esac
home=$(echo dl/ldc2-*/ | tr -d ' '); ldc="$PWD/${home}bin/ldc2"; "$ldc" --version | head -2
di="${home}import/ldc/libfuzzer.di"
git diff --no-index --stat "$di" runtime/druntime/src/ldc/libfuzzer.di || true
exe=; [ "$RUNNER_OS" = Windows ] && exe=.exe
ls "${home}"lib* | grep -i fuzz || true
link=()
if [ "$RUNNER_OS" = Windows ]; then
  # LDC's Windows package has nothing that defines the bounds of the coverage sections. This is what
  # compiler-rt's sanitizer_coverage_win_sections.cpp defines.
  cat > sections.c <<'C'
#pragma section(".SCOV$CA", read, write)
#pragma section(".SCOV$CZ", read, write)
#pragma section(".SCOVP$A", read)
#pragma section(".SCOVP$Z", read)
__declspec(allocate(".SCOV$CA")) unsigned long long __start___sancov_cntrs = 0;
__declspec(allocate(".SCOV$CZ")) unsigned char __stop___sancov_cntrs = 0;
__declspec(allocate(".SCOVP$A")) const unsigned long long __start___sancov_pcs = 0;
__declspec(allocate(".SCOVP$Z")) const unsigned long long __stop___sancov_pcs = 0;
C
  "/c/Program Files/LLVM/bin/clang.exe" -c sections.c -o sections.obj; link=(sections.obj)
fi
# fuzz_mixin.d with a module constructor that allocates
{ cat tests/sanitizers/fuzz_mixin.d; echo; echo '__gshared int* allocated; shared static this() { allocated = new int; }'; } > alloc.d
failed=0
one() { # one <what> <expected: ok|bad> <source> <flags...>
  local what=$1 want=$2 src=$3 out rc=0 got; shift 3
  if ! "$ldc" -g -fsanitize=fuzzer "$@" "$src" ${link[@]+"${link[@]}"} "-of=t$exe" > build.log 2>&1; then echo "RESULT $what: does not build"; head -20 build.log; failed=1; return; fi
  "./t$exe" -runs=2000000 > out.log 2>&1 || rc=$?
  if [ "$rc" != 0 ] && grep -q 'Assertion failure' out.log && grep -q 'deadly signal' out.log && ! grep -q 'No GC was initialized' out.log; then got=ok; else got=bad; fi
  echo "RESULT $what: exit $rc, $got (expected $want)"; grep -m4 -iE 'No GC|Assertion failure|deadly|ERROR' out.log || tail -5 out.log
  [ "$want" = any ] || [ "$got" = "$want" ] || failed=1
}
runs() { # runs <label> <expected with a module constructor that allocates>
  one "$1, allocating module constructor" "$2" alloc.d
  one "$1, fuzz_mixin.d" "$2" tests/sanitizers/fuzz_mixin.d
  if [ "$RUNNER_OS" != Windows ]; then
    one "$1, allocating module constructor, shared druntime" ok alloc.d -link-defaultlib-shared
  fi
}
cp runtime/druntime/src/ldc/libfuzzer.di "$di"; runs "after" ok
patch -R -p1 < "$patch"; cp runtime/druntime/src/ldc/libfuzzer.di "$di"
if [ "$RUNNER_OS" = Windows ]; then runs "before" bad; else runs "before" ok; fi
exit $failed
