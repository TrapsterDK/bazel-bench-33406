. ../bench/bazel-review/rules-kotlin-common.sh
package=//src/test/starlark/internal/jvm
mapped=(--experimental_output_paths=strip "--extra_toolchains=$package:path_mapping_toolchain")
library=$package:path_mapping_plugins_library

output_flags() {
  b aquery --include_commandline --include_param_files "$@" "mnemonic(KotlinKsp2, $library)" >ksp.aquery
  grep -E -A 1 -e '--generated_(sources|classes)_output' ksp.aquery
}

# Bazel looks for a working linux-sandbox when its server starts.
if [[ ${RUNNER_OS:-Linux} == Linux ]]; then
  sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
fi

use ksp-test
must_fail 'KotlinKsp2 --generated_sources_output' t "$package:kotlin_actions_path_mapped_test"
output_flags "${mapped[@]}"
output_flags >"$log.base"
if [[ ${RUNNER_OS:-Linux} == Linux ]]; then
  must_fail 'FileNotFoundException: bazel-out/.*-ksp-gen' \
    b build "${mapped[@]}" --strategy=KotlinKsp2=linux-sandbox "$library"
fi

use ksp-test ksp-fix
must_pass t "$package:path_mapping_tests"
output_flags "${mapped[@]}"
output_flags >"$log.fix"
cmp "$log.base" "$log.fix"
echo "OK: the flags are the same without path mapping"
if [[ ${RUNNER_OS:-Linux} == Linux ]]; then
  must_pass b build "${mapped[@]}" --strategy=KotlinKsp2=linux-sandbox "$library"
fi
rm ksp.aquery
unit_tests
