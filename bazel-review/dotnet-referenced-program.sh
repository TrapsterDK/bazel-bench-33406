# A test with a program in `deps` misses that program's deps.json.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests

use content-root referenced-program-deps-json.test
must_fail 'Referenced\.App\.deps\.json does not exist' b test $tests/referenced_program:referenced_program

use content-root referenced-program-deps-json
must_pass b test $tests/referenced_program/...

no_new_failures content-root "content-root referenced-program-deps-json" \
  b test --keep_going $tests/{appsettings,binary_args,binary_envs,blazor_wasm,common_unit,content_files,content_root,deps_json_output_group,exports,razor,runfiles,scoped_css,static_web_assets,publish}/...
