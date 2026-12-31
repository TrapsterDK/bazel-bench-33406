# Shared by the scripts for the rules_dotnet launchers.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests
launcher_tests=($tests/{runfiles,dotnet_tool,nuget_pack,binary_args,binary_envs,blazor_wasm,csharp_library_net48,file_path_with_spaces,netframework_binary,use_as_tool}/...)
# D: has no short names, so Bazel can't start tests with long paths there. The
# tests of the .NET Framework launcher are among them.
[[ $RUNNER_OS != Windows ]] || startup=(--output_base=C:/b)

# compiler_wrapper.bat is an input of the C# compiler worker, so the patch for
# the line endings rebuilds it, and Windows can't delete files of a running one.
stop_workers() { b shutdown; }

# A patch to .gitattributes only counts for files that Git writes again.
eval "patched_$(declare -f use)"
use() {
  cd "$root"
  git reset -q --hard
  git ls-files -z '*.bat' '*.bat.tpl' | xargs -0 rm -f
  patched_use "$@"
  git add -A 2>/dev/null
  git ls-files -z '*.bat' '*.bat.tpl' | xargs -0 rm -f
  git checkout -q -- .
}

# launcher <label>: builds the target and sets $launcher to its launcher.
launcher() {
  must_pass b build "$1"
  launcher=$(b cquery "$1" --output=starlark \
    --starlark:expr='target.files_to_run.executable.path' 2>/dev/null | tr -d '\r' | tail -n 1)
  [[ -f $launcher ]] || { echo "WRONG: no launcher '$launcher'"; exit 1; }
}

# manifest <launcher>: the Windows path of its runfiles manifest.
manifest() {
  local file=$1.runfiles_manifest
  [[ -f $file ]] || file=$1.runfiles/MANIFEST
  [[ -f $file ]] || { echo "WRONG: no manifest for $1" >&2; return 1; }
  cygpath -aw "$file"
}

# copy <label> <directory>: the launcher and its runfiles, without a manifest.
copy() {
  launcher "$1"
  rm -rf "$2"
  mkdir -p "$2"
  cp -L "$launcher" "$2/run.bat"
  cp -rL "$launcher.runfiles" "$2/run.bat.runfiles"
  rm -f "$2/run.bat.runfiles/MANIFEST"
}

no_runfiles_variables() {
  unset RUNFILES_DIR RUNFILES_MANIFEST_FILE RUNFILES_MANIFEST_ONLY JAVA_RUNFILES
}

run() (
  cd "$1"
  no_runfiles_variables
  RULES_DOTNET_NUGET_PUSH_DRY_RUN=1 ./run.bat 2>&1
)

prints() {
  local expected=$1
  shift
  "$@" >"$log.out" 2>&1 || { cat "$log.out"; return 1; }
  cat "$log.out"
  grep -qF -e "$expected" "$log.out"
}

# serves <launcher>: the dev server answers with the page of the app.
serves() (
  cd "$(dirname "$1")"
  no_runfiles_variables
  "./$(basename "$1")" --urls http://127.0.0.1:5123 >"$log.server" 2>&1 &
  server=$!
  status=1
  for _ in {1..60}; do
    if curl -fsS http://127.0.0.1:5123/ 2>/dev/null | grep -F '_framework/blazor.webassembly.js'; then
      status=0
      break
    fi
    kill -0 $server 2>/dev/null || break
    sleep 1
  done
  cat "$log.server"
  if winpid=$(cat "/proc/$server/winpid" 2>/dev/null); then
    [[ $status == 0 ]] || echo "WRONG: the server runs but did not serve the page in 60 seconds"
    taskkill /F /T /PID "$winpid" || true
  else
    code=0
    wait $server || code=$?
    echo "WRONG: the server exited by itself with exit code $code"
    status=1
  fi
  exit $status
)
