# With LF line endings, cmd can take the `:rlocation` in the middle of a later
# `call :rlocation` line for the label, if it is a multiple of 512 bytes after
# the end of the running `call` line.
source ../bench/bazel-review/dotnet-swift/launchers.sh
runfiles_dir=windows-launcher-runfiles-dir
crlf=windows-launcher-line-endings
line_endings_test=$tests/launcher_line_endings:launcher_line_endings_test
app=$tests/blazor_wasm:app
broken="'\"\"' is not recognized"
export LC_ALL=C

if [[ $RUNNER_OS != Windows ]]; then
  use $crlf.test
  must_fail 'do not end in CRLF' b test $line_endings_test
  use $crlf
  must_pass b test $line_endings_test
  echo "RESULT: all passed"
  exit 0
fi

# distances <launcher>: how far each later `:rlocation` is from the end of the
# first call.
distances() {
  awk 'BEGIN { BINMODE = 3 }
    first && (at = index($0, "call :rlocation")) {
      distance = offset + at + 4 - first
      printf "line %d: %d bytes = 512 * %d + %d\n", NR, distance, int(distance / 512), distance % 512
    }
    { offset += length($0) + 1 }
    !first && /^call :rlocation/ { first = offset }' "$1"
}

# sweep <launcher> <line ending> <expected line>: runs the launcher with a
# comment of 0 to 511 spaces after the first lookup, and sets $wrong to the
# lengths with which it prints anything else than the expected line.
sweep() {
  rm -rf D:/r/sweep
  mkdir -p D:/r/sweep
  awk -v eol="$2" 'BEGIN { BINMODE = 3 }
    { sub(/\r$/, "") }
    /^"%dotnet_executable%" exec/ { $0 = "echo \"%dotnet_executable%\" \"%devserver%\" \"%application%\" \"%contentroot%\"" }
    { line[NR] = $0 }
    !after && /DOTNET_ROOT=/ { after = NR }
    END {
      if (!after) exit 1
      for (n = 0; n < 512; n++) {
        file = "D:/r/sweep/" n ".bat"
        for (i = 1; i <= NR; i++) {
          printf "%s%s", line[i], eol >file
          if (i == after) printf "rem %" n "s%s", "", eol >file
        }
        close(file)
      }
    }' "$1"
  printf '@for /L %%%%n in (0,1,511) do @cmd /d /c %%%%n.bat >%%%%n.out 2>&1\r\n' >D:/r/sweep/all.cmd
  (
    cd D:/r/sweep
    no_runfiles_variables
    export RULES_DOTNET_NUGET_PUSH_DRY_RUN=1
    RUNFILES_DIR=$(cygpath -w "$1.runfiles")
    export RUNFILES_DIR
    cmd /d /c all.cmd
  )
  local n
  wrong=()
  for ((n = 0; n < 512; n++)); do
    mapfile -t lines <"D:/r/sweep/$n.out"
    [[ ${#lines[@]} == 1 && ${lines[0]} =~ $3 ]] || wrong+=("$n")
  done
}

use $crlf.test
must_fail 'do not end in CRLF' b test $line_endings_test
launcher $app
cp -L "$launcher" D:/launcher.bat
grep -n '^call :rlocation' D:/launcher.bat
distances D:/launcher.bat
start=$(awk 'BEGIN { BINMODE = 3 } { offset += length($0) + 1 } /^call :rlocation/ { print offset; exit }' D:/launcher.bat)
echo "the bytes from 16 before to 32 after 512 bytes after the first call:"
od -A d -c -j "$((start + 512 - 16))" -N 48 D:/launcher.bat

echo "--- the launcher of the base with its manifest, with echo on"
manifest=$launcher.runfiles_manifest
[[ -f $manifest ]] || manifest=$launcher.runfiles/MANIFEST
sed 's/^@echo off/@echo on/' D:/launcher.bat >D:/trace.bat
(
  no_runfiles_variables
  RUNFILES_MANIFEST_FILE=$(cygpath -aw "$manifest")
  export RUNFILES_MANIFEST_FILE
  env | grep -iE '^(RUNFILES|DOTNET)' || true
  code=0
  timeout 60 cmd /d /c 'D:\trace.bat' --urls http://127.0.0.1:5123 >"$log" 2>&1 </dev/null || code=$?
  tr -d '\r' <"$log" | grep -v '>rem ' | sed -n 1,200p
  echo "exit code $code"
)
grep -qF "$broken" "$log" || { echo "WRONG: not the failure of the copied launcher"; exit 1; }
must_fail "$broken" serves "$launcher"
echo "RESULT: the launcher of the base fails with a manifest too"

use $crlf
must_pass b test $line_endings_test
launcher $app
must_pass serves "$launcher"
echo "RESULT: the launcher with CRLF line endings serves the app"

use $runfiles_dir $crlf
copy $app D:/r/serve
must_pass serves D:/r/serve/run.bat
echo "RESULT: the copied launcher with CRLF line endings serves the app"

copy $tests/nuget_pack/push:push D:/r/push
status=0
for name in serve push; do
  case $name in
    serve) expected='^"D:[^"]*\\dotnet\.exe" "D:[^"]*\\blazor-devserver\.dll" "D:[^"]*\\serve\\app\.[a-z]+" "D:[^"]*\\blazor_wasm\\app"' ;;
    push) expected='^"D:[^"]*\\dotnet\.exe" nuget push "D:[^"]*\.nupkg" ' ;;
  esac
  for eol in '\n' '\r\n'; do
    sweep "D:/r/$name/run.bat" "$eol" "$expected"
    echo "RESULT: $name with $eol: ${#wrong[@]} of 512 lengths fail: ${wrong[*]}"
    if [[ ${#wrong[@]} != 0 ]]; then
      head -n 5 "D:/r/sweep/${wrong[0]}.out"
      [[ $eol == '\n' ]] || status=1
    elif [[ $eol == '\n' && $name == serve ]]; then
      echo "WRONG: LF line endings never fail"
      status=1
    fi
  done
done
[[ $status == 0 ]] || { echo "WRONG: see the lengths above"; exit 1; }
echo "RESULT: all passed"
