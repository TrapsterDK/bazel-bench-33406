set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
bazel() { command bazel "$1" --noannounce_rc "${@:2}"; }
export -f bazel
test=tests/integration/toolchain_windows_arm64/test.sh

bash $test
echo "OK: the test passes before this change"
git apply "$patches/cuda-component-dlls-test.patch"
code=0
bash -x $test > base.log 2>&1 || code=$?
tail -n 5 base.log
[ "$code" = 1 ] || { echo "ERROR: exit code $code without the fix, not 1"; exit 1; }
tail -n 1 base.log | grep -q 'bin/arm64' || { echo "ERROR: failed for another reason"; exit 1; }
rm base.log
git apply "$patches/cuda-component-dlls-fix.patch"
bash $test
echo "OK: the test passes with the fix"
command bazel test --noannounce_rc --test_output=errors //tests/...

# Every component finds its DLLs: in bin/ before CUDA 13, in bin/x64/ since then.
app=$PWD/tests/integration/component_dlls_query
mkdir "$app"
cp .bazelversion "$app/"
cd "$app"
touch BUILD.bazel
libs="cublas cudart cufft curand cusolver cusparse npp nvjitlink nvjpeg nvrtc"
cat > expected.txt <<'M'
cublas64
cublasLt64
cudart64
cufft64
cufftw64
curand64
cusolver64
cusparse64
nppc64
nppial64
nppicc64
nppidei64
nppif64
nppig64
nppim64
nppist64
nppisu64
nppitc64
npps64
nvJitLink
nvjpeg64
nvrtc64
M
for version in 12.6.3 13.4.2; do
  # Since CUDA 13, cudart.lib loads the runtime of the driver.
  case $version in 13.*) sed -i /cudart64/d expected.txt ;; esac
  bin=bin compiler=
  case $version in 13.*) bin=bin/x64 compiler='"crt", "nvvm", ' ;; esac
  cat > MODULE.bazel <<M
module(name = "component_dlls_query")

bazel_dep(name = "rules_cuda", version = "0.0.0")
local_path_override(
    module_name = "rules_cuda",
    path = "../../..",
)

cuda = use_extension("@rules_cuda//cuda:extensions.bzl", "toolchain")
cuda.redist_json(
    name = "cuda_redist",
    components = ["cccl", "nvcc", $compiler$(printf '"%s", ' $libs)],
    platforms = ["windows-x86_64"],
    version = "$version",
)
cuda.toolkit(name = "cuda")
use_repo(cuda, "cuda")
M
  targets=
  for lib in $libs; do
    [ "$lib" = cudart ] && lib=cuda_runtime
    targets="$targets @cuda//:$lib"
  done
  command bazel query --noannounce_rc "labels(shared_library, deps(set($targets)))" > dlls.txt
  grep '\.dll$' dlls.txt | tee found.txt
  grep "/$bin/[^/]*\.dll$" found.txt | sed 's|.*/||; s|_.*||' | LC_ALL=C sort | diff <(LC_ALL=C sort expected.txt) - ||
    { echo "ERROR: other DLLs in $version"; exit 1; }
  echo "OK: $version has all DLLs"
  command bazel clean --noannounce_rc --expunge
done
