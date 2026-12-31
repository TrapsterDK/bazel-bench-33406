# The Windows launchers fail if the runfiles are only a directory, or if the
# manifest in it names files that are gone.
source ../bench/bazel-review/dotnet-swift/launchers.sh
fix=windows-launcher-runfiles-dir
# Without CRLF line endings the dev server's launcher fails for another reason,
# see dotnet-launcher-line-endings.sh.
crlf=windows-launcher-line-endings
no_manifest='Manifest file .* does not exist'
tool_line='a net8.0 tool on .NET 9 or later'

copies() {
  copy $tests/dotnet_tool:old_major_tool D:/r/tool
  copy $tests/nuget_pack/push:push D:/r/push
  copy $tests/netframework_binary:app D:/r/net48
}

without_manifest() {
  rm D:/r/{tool,push,net48}/run.bat.runfiles/MANIFEST
}

use $fix.test
must_fail 'host/fxr' b test $tests/blazor_wasm:dev_server_runtime_test
echo "RESULT: dev_server_runtime_test fails without the change"
if [[ $RUNNER_OS == Windows ]]; then
  for case in 'True, ?False' 'False, ?False' 'False, ?True' 'True, ?True'; do
    must_fail "Failed : .*LauncherShouldFindRunfilesInDirectory\($case\)" b test $tests/runfiles:runfiles_test
  done
  copies
  must_fail "$gone" prints "$tool_line" run D:/r/tool
  must_fail "$gone" pushes D:/r/push
  must_fail "$gone" run D:/r/net48
  without_manifest
  must_fail "$no_manifest" run D:/r/tool
  must_fail "$no_manifest" pushes D:/r/push
  must_fail "$no_manifest" run D:/r/net48
  echo "RESULT: the copied launchers fail without the change, with an old manifest and with none"
else
  # The launcher for the other systems already looks in the directory.
  must_pass b test $tests/runfiles:runfiles_test
fi

use $fix
must_pass b test $tests/blazor_wasm:dev_server_runtime_test
echo "RESULT: dev_server_runtime_test passes with the change"
must_pass b test $tests/runfiles:runfiles_test
if [[ $RUNNER_OS == Windows ]]; then
  copies
  for manifest in old no; do
    [[ $manifest == old ]] || without_manifest
    must_pass prints "$tool_line" run D:/r/tool
    must_pass pushes D:/r/push
    must_pass run D:/r/net48
    echo "RESULT: the copied launchers run with $manifest manifest"
  done
fi

no_new_failures "" $fix b test --keep_going "${launcher_tests[@]}"
echo "RESULT: no new failures in the launcher tests with this change alone"

if [[ $RUNNER_OS == Windows ]]; then
  use $fix.test $crlf
  copy $tests/blazor_wasm:app D:/r/serve
  must_fail "$gone" serves D:/r/serve/run.bat
  use $fix $crlf
  copy $tests/blazor_wasm:app D:/r/serve
  must_pass serves D:/r/serve/run.bat
  rm D:/r/serve/run.bat.runfiles/MANIFEST
  must_pass serves D:/r/serve/run.bat
  echo "RESULT: the copied dev server serves the app with this change and $crlf together"
fi
echo "RESULT: all passed"
