# The worker doubles backslashes in response files, which the Windows tools keep.
source ../bench/bazel-review/dotnet-swift/swift.sh
parent=response-file-write-errors
fix=windows-response-file-quoting
runner_test=//tools/worker:swift_runner_test

if [[ $RUNNER_OS != Windows ]]; then
  use $parent $fix
  must_pass b test $runner_test
  no_android_repositories
  exit 0
fi

# Swift from swift.org, and the C headers and libraries of the image's own
# Visual Studio, as in upstream's Windows job.
version=6.3.2
# curl.exe can't write to a path of the shell's own /tmp.
setup=$(cygpath -m "$(mktemp -d)")
curl -fsSL -o "$setup/swift.exe" \
  "https://download.swift.org/swift-$version-release/windows10/swift-$version-RELEASE/swift-$version-RELEASE-windows10.exe"
"$setup/swift.exe" -q -log "$(cygpath -w "$setup/swift.log")" || { tail -n 50 "$setup/swift.log"; exit 1; }
printf '@call "%s\\Auxiliary\\Build\\vcvars64.bat" >nul\r\n@set\r\n' "$BAZEL_VC" >"$setup/vc.bat"
cmd /c "$(cygpath -w "$setup/vc.bat")" | tr -d '\r' >"$setup/vc.env"
for name in INCLUDE LIB VCToolsInstallDir WindowsSdkDir WindowsSDKVersion; do
  value=$(sed -n "s/^$name=//Ip" "$setup/vc.env")
  [[ -n $value ]] || { echo "WRONG: vcvars64.bat sets no $name"; exit 1; }
  export "$name=${value%\\}"
done
swift=$(cygpath -u "$LOCALAPPDATA")/Programs/Swift
SDKROOT=$(cygpath -w "$swift/Platforms/$version/Windows.platform/Developer/SDKs/Windows.sdk")
export SDKROOT
PATH="$swift/Toolchains/$version+Asserts/usr/bin:$swift/Runtimes/$version/usr/bin:$swift/Tools/$version:$(cygpath -u "$VCToolsInstallDir")/bin/Hostx64/x64:$(cygpath -u "$WindowsSdkDir")/bin/$WindowsSDKVersion/x64:$PATH"
export PATH
swiftc --version

probe() {
  mkdir -p probe
  cat >probe/BUILD <<'EOF'
load("//swift:swift_library.bzl", "swift_library")

swift_library(
    name = "jobs",
    srcs = ["probe.swift"],
    copts = ["-###"],
)

swift_library(
    name = "probe",
    srcs = ["probe.swift"],
    copts = [
        "-Xllvm",
        "-enable-name-compression=false",
    ],
)
EOF
  echo 'public func double(_ x: Int) -> Int { x > 0 ? x * 2 : 0 }' >probe/probe.swift
}

# Prints how many backslashes separate `execroot` and `_main` in the option for
# `-debug-prefix-map`, as the compiler's driver read it. `-###` only prints the
# jobs, so the action fails for its missing outputs.
separators() {
  b build //probe:jobs >"$log" 2>&1 || true
  local found
  found=$(grep -oE 'execroot\\+_main=\.' "$log" | head -n 1 | tr -cd '\\') || true
  [[ -n $found ]] || { tail -n 150 "$log" >&2; echo "WRONG: no prefix map in the jobs" >&2; return 1; }
  echo "${#found}"
}

# Prints the absolute paths in the coverage mapping of an object file.
coverage_paths() {
  must_pass b build -c opt --collect_code_coverage --instrumentation_filter=//probe \
    --features=swift.coverage_prefix_map //probe >&2
  local object
  object=$(find -L bazel-bin/probe/ -name '*.o' -o -name '*.obj' | head -n 1)
  [[ -n $object ]] || { echo "WRONG: no object file" >&2; return 1; }
  grep -aoE '[A-Za-z]:[\\/]+b[\\/]+execroot[\\/]+_main' "$object" | sort -u || true
}

use $parent
probe
before=$(separators)
paths=$(coverage_paths)
echo "without the change: $before backslashes, coverage names: ${paths:-only relative}"
[[ -n $paths ]] || { echo "WRONG: the coverage prefix map already matches"; exit 1; }

use $parent $fix
probe
after=$(separators)
paths=$(coverage_paths)
echo "with the change: $after backslashes, coverage names: ${paths:-only relative}"
[[ $before == $((after * 2)) ]] || { echo "WRONG: expected half the backslashes"; exit 1; }
[[ -z $paths ]] || { echo "WRONG: the coverage prefix map does not match"; exit 1; }

quoting_test=(b test $runner_test --test_filter='QuoteForResponseFileTest.*')
must_pass "${quoting_test[@]}" --test_output=all
# A filter that matches no test passes too.
grep -F '[  PASSED  ] 1 test.' "$log" || { tail -n 150 "$log"; echo "WRONG: the quoting test did not run"; exit 1; }
echo "RESULT: the quoting test passes with the change"

# The old quoting, which the test must reject for its doubled backslashes.
sed -i '/^std::string QuoteForResponseFile/,/^}/s/^#if defined(_WIN32)$/#if 0/' tools/worker/swift_runner.cc
grep -q '^#if 0$' tools/worker/swift_runner.cc
must_fail '\[  FAILED  \] QuoteForResponseFileTest\.QuotesForThePlatform' "${quoting_test[@]}" --test_output=errors
sed -n '/^\[ RUN  /,/^\[  FAILED  \]/p' "$log"
grep -qF 'Which is: "\"C:\\\\a\\\\b.swift\""' "$log" || { echo "WRONG: failed for another reason"; exit 1; }
echo "RESULT: the quoting test fails with the old quoting"

no_new_failures $parent "$parent $fix" b test --keep_going --test_output=errors \
  //examples/xplatform/{xctest,swift_testing} //tools/worker/... //tools/common/...
# Other cases of swift_runner_test may fail on Windows in both runs, which would
# hide a new one in the list of targets.
if [[ -f $log.with ]]; then
  failed_cases() { grep -oE '^\[  FAILED  \] \w+\.\w+' "$1" | sort -u || true; }
  new=$(comm -23 <(failed_cases "$log.with") <(failed_cases "$log"))
  [[ -z $new ]] || { tail -n 200 "$log.with"; printf 'WRONG: new failed cases:\n%s\n' "$new"; exit 1; }
fi
echo "RESULT: no new failures"

use $parent $fix
must_pass b build //tools/... @swift_argument_parser//:ArgumentParser //examples/xplatform/{hello_world,shared_library,proto}
no_android_repositories
echo "RESULT: all passed"
