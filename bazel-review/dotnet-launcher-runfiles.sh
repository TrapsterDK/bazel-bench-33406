# The Windows launchers fail if the runfiles are a directory without a manifest.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests
# D: has no short names, so Bazel can't start tests with long paths there. The
# tests of the .NET Framework launcher are among them.
[[ $RUNNER_OS != Windows ]] || startup=(--output_base=C:/b)
fix=windows-launcher-runfiles-dir

# copy <label> <directory>: the launcher and its runfiles, without a manifest.
copy() {
  local launcher
  must_pass b build "$1"
  launcher=$(b cquery "$1" --output=starlark \
    --starlark:expr='target.files_to_run.executable.path' 2>/dev/null | tr -d '\r' | tail -n 1)
  rm -rf "$2"
  mkdir -p "$2"
  cp -L "$launcher" "$2/run.bat"
  cp -rL "$launcher.runfiles" "$2/run.bat.runfiles"
  rm -f "$2/run.bat.runfiles/MANIFEST"
}

run() (
  cd "$1"
  unset RUNFILES_DIR RUNFILES_MANIFEST_FILE RUNFILES_MANIFEST_ONLY JAVA_RUNFILES
  RULES_DOTNET_NUGET_PUSH_DRY_RUN=1 ./run.bat 2>&1
)

prints() {
  local expected=$1
  shift
  "$@" >"$log.out" 2>&1 || { cat "$log.out"; return 1; }
  cat "$log.out"
  grep -qF -e "$expected" "$log.out"
}

# serves <directory>: the copied dev server answers with the page of the app.
serves() (
  cd "$1"
  unset RUNFILES_DIR RUNFILES_MANIFEST_FILE RUNFILES_MANIFEST_ONLY JAVA_RUNFILES
  ./run.bat --urls http://127.0.0.1:5123 >"$log.server" 2>&1 &
  status=1
  for _ in {1..60}; do
    if curl -fsS http://127.0.0.1:5123/ 2>/dev/null | grep -F '_framework/blazor.webassembly.js'; then
      status=0
      break
    fi
    sleep 1
  done
  cat "$log.server"
  taskkill /F /T /PID "$(cat "/proc/$!/winpid")" || true
  exit $status
)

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

use $fix
must_pass b test $tests/runfiles:runfiles_test
if [[ $RUNNER_OS == Windows ]]; then
  copy $tests/dotnet_tool:old_major_tool D:/r/tool
  must_pass prints 'a net8.0 tool on .NET 9 or later' run D:/r/tool
  copy $tests/nuget_pack/push:push D:/r/push
  must_pass prints 'nuget push' run D:/r/push
  copy $tests/netframework_binary:app D:/r/net48
  must_pass run D:/r/net48
fi

no_new_failures "" $fix \
  b test --keep_going $tests/{runfiles,dotnet_tool,nuget_pack,binary_args,binary_envs,blazor_wasm,csharp_library_net48,file_path_with_spaces,netframework_binary,use_as_tool}/...

if [[ $RUNNER_OS == Windows ]]; then
  use $fix
  copy $tests/blazor_wasm:app D:/r/serve
  must_pass serves D:/r/serve
fi
