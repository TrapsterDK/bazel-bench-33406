# The Windows launchers fail if the runfiles are a directory without a manifest.
source ../bench/bazel-review/dotnet-swift/launchers.sh
fix=windows-launcher-runfiles-dir
# Without CRLF line endings the dev server's launcher fails for another reason,
# see dotnet-launcher-line-endings.sh.
crlf=windows-launcher-line-endings

use $fix.test
if [[ $RUNNER_OS == Windows ]]; then
  must_fail 'LauncherShouldFindRunfilesWithoutManifest' b test $tests/runfiles:runfiles_test
  copy $tests/dotnet_tool:old_major_tool D:/r/tool
  must_fail 'Manifest file .* does not exist' run D:/r/tool
  copy $tests/nuget_pack/push:push D:/r/push
  must_fail 'Manifest file .* does not exist' run D:/r/push
  copy $tests/netframework_binary:app D:/r/net48
  must_fail 'Manifest file .* does not exist' run D:/r/net48
  copy $tests/blazor_wasm:app D:/r/serve
  must_fail 'Manifest file .* does not exist' run D:/r/serve
else
  # The launcher for the other systems already looks in the directory.
  must_pass b test $tests/runfiles:runfiles_test
fi

use $fix $crlf
must_pass b test $tests/runfiles:runfiles_test $tests/launcher_line_endings:launcher_line_endings_test
if [[ $RUNNER_OS == Windows ]]; then
  copy $tests/dotnet_tool:old_major_tool D:/r/tool
  must_pass prints 'a net8.0 tool on .NET 9 or later' run D:/r/tool
  copy $tests/nuget_pack/push:push D:/r/push
  must_pass prints 'nuget push' run D:/r/push
  copy $tests/netframework_binary:app D:/r/net48
  must_pass run D:/r/net48
fi

no_new_failures "" "$fix $crlf" \
  b test --keep_going $tests/{runfiles,dotnet_tool,nuget_pack,binary_args,binary_envs,blazor_wasm,csharp_library_net48,file_path_with_spaces,netframework_binary,use_as_tool}/...

if [[ $RUNNER_OS == Windows ]]; then
  use $fix $crlf
  copy $tests/blazor_wasm:app D:/r/serve
  must_pass serves D:/r/serve/run.bat
fi
echo "RESULT: all passed"
