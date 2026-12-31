# A test with a program in `deps` misses that program's deps.json.
source ../bench/bazel-review/dotnet-swift/common.sh
tests=//dotnet/private/tests

# Bazel starts a test whose path is over the Windows limit by its short name. Show
# how an existing test with such a path does on each drive, then use C:, where
# the tests of the last step can start.
if [[ $RUNNER_OS == Windows ]]; then
  use content-root
  for drive in D: C:; do
    fsutil 8dot3name query $drive || true
    startup=(--output_base=$drive/b)
    if b test $tests/content_files:content_files_runtime_test >"$log" 2>&1; then
      echo "long path on $drive passed"
    else
      echo "long path on $drive failed"
      grep -m 1 -oE 'cannot shorten the path enough' "$log" || tail -n 60 "$log"
    fi
    [[ $drive == C: ]] || b shutdown
  done
fi

use content-root referenced-program-deps-json.test
must_fail 'Referenced\.App\.deps\.json does not exist' b test $tests/referenced_program:adds_files

use content-root referenced-program-deps-json
must_pass b test $tests/referenced_program/...

no_new_failures content-root "content-root referenced-program-deps-json" \
  b test --keep_going $tests/{appsettings,binary_args,binary_envs,blazor_wasm,common_unit,content_files,content_root,deps_json_output_group,exports,razor,runfiles,scoped_css,static_web_assets,publish}/...
