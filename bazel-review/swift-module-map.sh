# A module map names the output root, which a path mapped action calls otherwise.
source ../bench/bazel-review/dotnet-swift/swift.sh
fix=module-map-output-root
filters=-android
targets=(//test/... -//test/hermetic_pcm:lldb_explicit_modules_test)
if [[ $RUNNER_OS == macOS ]]; then
  if [[ -d /Applications/Xcode_26.2.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode_26.2.app/Contents/Developer
  fi
  xcodebuild -version
  filters+=,-latest-xcode
fi

use $fix.test
must_fail 'in the module map' b test //test:module_map

use $fix
must_pass b test //test:module_map

if [[ $RUNNER_OS == macOS ]]; then
  example=//examples/apple/objc_interop_modulemap
  mapped=(--experimental_output_paths=strip --modify_execution_info=ObjcCompile=+supports-path-mapping)
  use
  must_pass b build $example
  must_fail "Printer-Swift\.h.* not found|could not build module" b build "${mapped[@]}" $example
  use $fix
  must_pass b build $example
  must_pass b build "${mapped[@]}" $example
fi

no_new_failures "" $fix b test --keep_going --build_tests_only \
  --test_tag_filters=$filters -- "${targets[@]}"
no_android_repositories
