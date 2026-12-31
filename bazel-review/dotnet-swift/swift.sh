# The repository's own .bazelrc accepts the licences of the Android SDK and NDK,
# and MODULE.bazel registers toolchains from both, which makes every build fetch
# them. These scripts need neither. They pass the other flags of the .bazelrc
# themselves, and no-android.patch takes the two toolchains out. rules_android
# then uses an empty SDK, unless the environment names an installed one.
source ../bench/bazel-review/dotnet-swift/common.sh
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
startup+=(--noworkspace_rc)
always=(no-android)
common_flags=(
  --check_direct_dependencies=off
  --module_mirrors=https://bcr.cloudflaremirrors.com
  --experimental_downloader_config=.bazel_downloader_config
  --incompatible_allow_tags_propagation
  --@rules_python//python/config_settings:bootstrap_impl=script
  --incompatible_default_to_explicit_init_py
  --host_macos_minimum_os=14.0
  --macos_minimum_os=14.0
  --host_platform=@platforms_contrib//host:host
  --features=treat_warnings_as_errors
  --worker_sandboxing
  --java_language_version=17
  --java_runtime_version=remotejdk_17
  --tool_java_language_version=17
  --tool_java_runtime_version=remotejdk_17
  --features=external_include_paths
  --host_features=external_include_paths
)
case $RUNNER_OS in
  Windows)
    common_flags+=(
      --noworker_sandboxing
      "--per_file_copt=external/.*protobuf.*/generated_message_tctable_lite[.]cc@/wd4715"
      "--host_per_file_copt=external/.*protobuf.*/generated_message_tctable_lite[.]cc@/wd4715"
      --features=-external_include_paths
      --host_features=-external_include_paths
    )
    ;;
  *)
    common_flags+=(
      --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1
      "--per_file_copt=external/.*zlib.*/.*.c@-Wno-deprecated-non-prototype"
      "--per_file_copt=external/.*protobuf.*/.*@-Wno-unused-private-field,-Wno-deprecated-declarations"
      "--host_per_file_copt=external/.*protobuf.*/.*@-Wno-unused-private-field,-Wno-deprecated-declarations"
    )
    ;;
esac
# Windows can't delete a running program, so a patch that changes the persistent
# worker can't be built while the worker of the last build runs.
if [[ $RUNNER_OS == Windows ]]; then
  stop_workers() {
    bazel "${startup[@]}" shutdown --noannounce_rc
    local _
    for _ in {1..30}; do
      tasklist | grep -i '^worker\.exe' >/dev/null || return 0
      sleep 1
    done
    echo "WRONG: worker.exe still runs"
    exit 1
  }
fi
if [[ $RUNNER_OS == Linux ]]; then
  common_flags+=(--repo_env=CC=clang --//test:apple_build_tests=False)
fi

no_android_repositories() {
  local external
  external=$(bazel "${startup[@]}" info --noannounce_rc output_base 2>/dev/null | tr -d '\r')/external
  [[ -d $external ]] || { echo "WRONG: no directory $external"; exit 1; }
  if ls "$external" | grep -E 'hermetic_android_toolchains\+\+|androidndk|android_emulator|android_system_image'; then
    echo "WRONG: fetched an Android repository"
    exit 1
  fi
  echo "no Android SDK or NDK was fetched"
}
