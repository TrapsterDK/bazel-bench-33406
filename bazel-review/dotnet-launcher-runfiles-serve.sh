# The last part of dotnet-launcher-runfiles.sh alone: the copied dev server.
source ../bench/bazel-review/dotnet-swift/launchers.sh
fix=windows-launcher-runfiles-dir
crlf=windows-launcher-line-endings

use $crlf
copy $tests/blazor_wasm:app D:/r/serve
must_fail 'Manifest file .* does not exist' run D:/r/serve

use $fix $crlf
copy $tests/blazor_wasm:app D:/r/serve
must_pass serves D:/r/serve/run.bat
echo "RESULT: the copied dev server passes with this change and $crlf together"
echo "RESULT: all passed"
