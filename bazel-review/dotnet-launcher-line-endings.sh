# With LF line endings, cmd can take the `:rlocation` in the middle of a later
# `call :rlocation` line for the label, if it is a multiple of 512 bytes after
# the end of the running `call` line.
source ../bench/bazel-review/dotnet-swift/launchers.sh
crlf=windows-launcher-line-endings
app=$tests/blazor_wasm:app
broken="'\"\"' is not recognized"
export LC_ALL=C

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
  local manifest
  manifest=$(manifest "$1")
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
    export RUNFILES_MANIFEST_FILE=$manifest
    cmd /d /c all.cmd
  )
  local n
  wrong=()
  for ((n = 0; n < 512; n++)); do
    mapfile -t lines <"D:/r/sweep/$n.out"
    [[ ${#lines[@]} == 1 && ${lines[0]} =~ $3 ]] || wrong+=("$n")
  done
}

use
launcher $app
cp -L "$launcher" D:/launcher.bat
grep -n '^call :rlocation' D:/launcher.bat
distances D:/launcher.bat
start=$(awk 'BEGIN { BINMODE = 3 } { offset += length($0) + 1 } /^call :rlocation/ { print offset; exit }' D:/launcher.bat)
echo "the bytes from 16 before to 32 after 512 bytes after the first call:"
od -A d -c -j "$((start + 512 - 16))" -N 48 D:/launcher.bat

echo "--- the launcher of the base with its manifest, with echo on"
manifest=$(manifest "$launcher")
sed 's/^@echo off/@echo on/' D:/launcher.bat >D:/trace.bat
(
  no_runfiles_variables
  export RUNFILES_MANIFEST_FILE=$manifest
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
launcher $app
must_pass serves "$launcher"
echo "RESULT: the launcher with CRLF line endings serves the app"

# Both launchers still find their runfiles through the manifest here.
failed=0
for name in serve push; do
  case $name in
    serve)
      label=$app
      expected='^"[^"]+[\\/]dotnet\.exe" "[^"]+[\\/]blazor-devserver\.dll" "[^"]+[\\/]serve[\\/]app\.[a-z]+" "[^"]+[\\/]blazor_wasm[\\/]app"'
      ;;
    push)
      label=$tests/nuget_pack/push:push
      expected='^"[^"]+[\\/]dotnet\.exe" nuget push "[^"]+\.nupkg" '
      ;;
  esac
  launcher $label
  for eol in '\n' '\r\n'; do
    sweep "$launcher" "$eol" "$expected"
    echo "RESULT: $name with $eol: ${#wrong[@]} of 512 lengths fail: ${wrong[*]}"
    if [[ ${#wrong[@]} != 0 ]]; then head -n 5 "D:/r/sweep/${wrong[0]}.out"; fi
    case $eol in
      '\n') [[ ${#wrong[@]} != 0 && ${#wrong[@]} != 512 ]] || { echo "WRONG: $name must fail with some lengths and LF"; failed=1; } ;;
      *) [[ ${#wrong[@]} == 0 ]] || { echo "WRONG: $name fails with CRLF"; failed=1; } ;;
    esac
  done
done
[[ $failed == 0 ]] || exit 1

no_new_failures "" $crlf b test --keep_going "${launcher_tests[@]}"
echo "RESULT: no new failures in the launcher tests"
echo "RESULT: all passed, with this change alone"
