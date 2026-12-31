# scalacopts that start with "--" reach scalac, and so do the ones after them.
set -eu
. ../bench/bazel-review/test-then-fix.sh
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
mkdir dashes
cat > dashes/BUILD <<'BUILD'
load("//scala:scala.bzl", "scala_library")
scala_library(name = "one", srcs = ["A.scala"], scalacopts = ["-deprecation", "-Xfatal-warnings"])
scala_library(name = "two", srcs = ["A.scala"], scalacopts = ["--deprecation", "-Xfatal-warnings"])
BUILD
cat > dashes/A.scala <<'SCALA'
object A { def use = List(1).toStream }
SCALA
# expect <exit code> <target>
expect() {
  code=0
  run build --repo_env=SCALA_VERSION=2.13.18 "$2" > build.log 2>&1 || code=$?
  tail -n 20 build.log
  [ "$code" = "$1" ] || { echo "ERROR: $2: exit code $code, not $1"; exit 1; }
  [ "$1" = 0 ] || grep -q "is deprecated" build.log || { echo "ERROR: failed for another reason"; exit 1; }
}
expect 1 //dashes:one
expect 0 //dashes:two
echo "RESULT base: -deprecation -Xfatal-warnings fails the build, --deprecation -Xfatal-warnings is ignored"
fails_then_passes rules-scala-double-dash //src/java/io/bazel/rulesscala/scalac/compileoptions:CompileOptionsTest keepsCompilerOptionsThatStartWithTwoDashes
expect 1 //dashes:one
expect 1 //dashes:two
echo "RESULT fix: both spellings fail the build"
rm -rf dashes build.log
# The arguments of every Scala compile change, so run what the CI of the project runs.
run test --keep_going --test_output=errors --local_resources=nested_bazel=2 -- //... -//test_expect_failure/...
echo "RESULT covering tests passed"
