# Runs bazel coverage with several classpath limits. $1: bazel-tools runner or the java_tools v23.0 runner
D=manual_test/coverage_local_jacocorunner
args=(--lockfile_mode=update)
if [ "$1" = v23 ]; then
  curl -fsSL --retry 5 -o jt.zip https://github.com/bazelbuild/java_tools/releases/download/java_v23.0/java_tools-v23.0.zip
  /c/Windows/System32/tar.exe -xf jt.zip java_tools/JacocoCoverage_jarjar_deploy.jar && cp java_tools/JacocoCoverage_jarjar_deploy.jar $D/ || exit 1
  args+=(--extra_toolchains=//$D:local_jacocorunner_scala_toolchain)
fi
runner=$1; shift
T=test/coverage_scalatest/test-scalatest
for runfiles in "$@"; do
  for limit in default 0; do
    a=("${args[@]}"); [ $limit = default ] || a+=("--test_arg=--wrapper_script_flag=--classpath_limit=$limit")
    [ $runfiles = default ] || a+=($runfiles)
    rm -f bazel-testlogs/$T/coverage.dat 2>/dev/null || true
    bazel coverage "${a[@]}" //${T%/*}:${T##*/} >out.log 2>&1; rc=$?
    grep -E "^ERROR|PASSED|FAILED" out.log | head -3
    grep -E "Exception|Classpath JAR" bazel-testlogs/$T/test.log | sort | uniq -c | head -3
    echo "CASE runner=$runner bazel=$USE_BAZEL_VERSION runfiles=$runfiles limit=$limit exit=$rc sources=$(grep -c '^SF:' bazel-testlogs/$T/coverage.dat)"
  done
done
bazel shutdown
