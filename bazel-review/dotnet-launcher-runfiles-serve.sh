# The last part of dotnet-launcher-runfiles.sh alone: the copied dev server.
source ../bench/bazel-review/dotnet-swift/launchers.sh
fix=windows-launcher-runfiles-dir
crlf=windows-launcher-line-endings

# sdk <runfiles directory>: what is in it of the SDK that runs the server.
sdk() {
  echo "--- the SDK in $1, of $(find -L "$1" -type f | wc -l) files:"
  local directory
  for directory in "$1"/*dotnet_sdk*; do
    echo "$directory: $(find -L "$directory" -type f | wc -l) files"
    find -L "$directory" -maxdepth 4 | sort | sed -n 1,60p || true
  done
}

use $fix.test $crlf
must_fail 'host/fxr' b test $tests/blazor_wasm:dev_server_runtime_test
copy $tests/blazor_wasm:app D:/r/serve
sdk "$launcher.runfiles"
must_fail 'Manifest file .* does not exist' run D:/r/serve

use $fix $crlf
must_pass b test $tests/blazor_wasm/...
copy $tests/blazor_wasm:app D:/r/serve
sdk "$launcher.runfiles"
sdk D:/r/serve/run.bat.runfiles
must_pass serves D:/r/serve/run.bat
echo "RESULT: the copied dev server passes with this change and $crlf together"
echo "RESULT: all passed"
