# A web app for .NET 10 or later misses the scripts of Blazor.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests
fix=web-framework-assets

e2e() {
  cd "$root/$1"
  shift
  "$@"
}

# Prints the targets of the .NET 11 WebAssembly publish that are from the
# package with the scripts, which it doesn't need.
wasm_scripts_package() {
  cd "$root/e2e/net11.0"
  b cquery 'deps(//blazor_wasm:publish)' >"$log.cquery" 2>"$log" || { tail -n 150 "$log" >&2; echo "WRONG: cquery failed" >&2; exit 1; }
  grep -q 'wasm_sdk' "$log.cquery" || { echo "WRONG: the cquery doesn't show the packs" >&2; exit 1; }
  grep -E 'internal_assets' "$log.cquery" || true
}

use $fix.test
must_fail 'FAILED: GET _framework/blazor\.web\.js' b test $tests/static_web_assets/app
must_fail 'FAILED: published: wwwroot/_framework/blazor\.web\.js' b test $tests/publish/static_web_assets:static_web_assets_test
must_pass b test $tests/static_web_assets/two_frameworks

# The first version of the change: a target that depends on two web apps got the
# scripts of both, and a .NET 11 WebAssembly publish fetched the package.
use $fix $fix.propagated
must_fail 'serves two different files at "_framework/blazor\.(server|web)\.js"' b test $tests/static_web_assets/two_frameworks
found=$(wasm_scripts_package)
echo "$found"
[[ $found == *internal_assets* ]] || { echo "WRONG: the cquery can't find the package"; exit 1; }

use $fix
found=$(wasm_scripts_package)
[[ -z $found ]] || { echo "WRONG: the WebAssembly publish uses the package: $found"; exit 1; }
cd "$root"
must_pass b test $tests/static_web_assets/{app,package,scripts,two_frameworks} $tests/publish/static_web_assets:static_web_assets_test
must_pass b test $tests/{blazor_wasm,razor,scoped_css}/...

# Without the check for a script that a dependency serves already.
sed -i 's/ and "_framework\/" + file\.basename not in served$//' dotnet/private/rules/common/binary.bzl
must_fail 'serves two different files at "_framework/blazor\.web\.js"' b test $tests/static_web_assets/scripts

no_new_failures "" $fix \
  b test --keep_going $tests/{blazor_wasm,frameworks,packs,publish,razor,releases,scoped_css,static_web_assets}/...

for directory in e2e/net10.0 e2e/net11.0 e2e/web_sdk; do
  no_new_failures "" $fix e2e $directory b test --keep_going //...
done
