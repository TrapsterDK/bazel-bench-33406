# A web app for .NET 10 or later misses the scripts of Blazor.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests
fix=web-framework-assets

use $fix.test
must_fail 'FAILED: GET _framework/blazor\.web\.js' b test $tests/static_web_assets/app
must_fail 'FAILED: published: wwwroot/_framework/blazor\.web\.js' b test $tests/publish/static_web_assets:static_web_assets_test

use $fix
must_pass b test $tests/static_web_assets/app $tests/publish/static_web_assets:static_web_assets_test

no_new_failures "" $fix \
  b test --keep_going $tests/{blazor_wasm,frameworks,packs,publish,razor,releases,scoped_css,static_web_assets}/...

e2e() {
  cd "$root/$1"
  shift
  "$@"
}
for directory in e2e/net10.0 e2e/net11.0 e2e/web_sdk; do
  no_new_failures "" $fix e2e $directory b test --keep_going //...
done
