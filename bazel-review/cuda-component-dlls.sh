set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
bazel() { command bazel "$1" --noannounce_rc "${@:2}"; }
export -f bazel
test=tests/integration/toolchain_windows_arm64/test.sh
cross_major() {
  bash tests/integration/test_all.sh --no-root --no-none --no-rules --no-components --no-redist --no-redist-multi \
    --no-redist-collision --no-redist-version-gate --no-versioned-headers --no-redist-rdc-culibos --no-windows-arm64
}

bash $test
cross_major
echo "OK: both tests pass before this change"
git apply "$patches/cuda-component-dlls-test.patch"
code=0
bash -x $test > base.log 2>&1 || code=$?
tail -n 5 base.log
[ "$code" = 1 ] || { echo "ERROR: exit code $code without the fix, not 1"; exit 1; }
tail -n 1 base.log | grep -q 'bin/arm64' || { echo "ERROR: failed for another reason"; exit 1; }
code=0
cross_major > base.log 2>&1 || code=$?
tail -n 5 base.log
[ "$code" = 1 ] || { echo "ERROR: exit code $code of the cross-major test without the fix, not 1"; exit 1; }
tail -n 2 base.log | grep -q 'cudart64_12' || { echo "ERROR: the cross-major test failed for another reason"; exit 1; }
rm base.log
git apply "$patches/cuda-component-dlls-fix.patch"
bash $test
cross_major
echo "OK: both tests pass with the fix"
sed -i.orig '/name = "cudart_lib"/,/^)/s/(13, 0),/(99, 0),/' cuda/private/templates/BUILD.cudart
code=0
cross_major > split.log 2>&1 || code=$?
tail -n 3 split.log
[ "$code" = 1 ] && tail -n 2 split.log | grep -q 'cudart64_13' ||
  { echo "ERROR: the cross-major test doesn't fail without the version split, exit code $code"; exit 1; }
rm split.log
mv cuda/private/templates/BUILD.cudart.orig cuda/private/templates/BUILD.cudart
# The failed run leaves links that //tests/... would follow.
(cd tests/integration/toolchain_redist_json_cross_major && bazel clean && bazel shutdown)
echo "OK: the cross-major test fails without the version split of cudart"
command bazel test --noannounce_rc --test_output=errors //tests/...

# Every component finds its DLLs: in lib/ up to CUDA 11.6.0, in bin/ before CUDA 13, in bin/x64/ since then.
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
nvrtc-builtins64
M
cp expected.txt all.txt
all_libs=$libs
for version in 11.5.2 11.6.2 12.6.3 13.4.2; do
  cp all.txt expected.txt
  libs=$all_libs bin=bin compiler=
  case $version in
    11.*)
      libs=${all_libs/ nvjitlink/}
      sed -i /nvJitLink/d expected.txt
      ;;
    13.*)
      # Since CUDA 13, cudart.lib loads the runtime of the driver.
      sed -i /cudart64/d expected.txt
      bin=bin/x64 compiler='"crt", "nvvm", '
      ;;
  esac
  case $version in
    11.5.2) bin=lib ;;
    # Only cudart is still in lib/.
    11.6.2) bin='\(bin\|lib\)' ;;
  esac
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

# A local toolkit keeps its DLLs where they are.
toolkit=$(mktemp -d)
mkdir -p "$toolkit"/{bin/x64,lib64/x64,include}
touch "$toolkit"/bin/x64/{curand64_10,cudart64_12}.dll "$toolkit"/lib64/x64/{curand,cudart,cudadevrt}.lib
printf '#!/bin/sh\necho "Cuda compilation tools, release 12.6, V12.6.85"\n' > "$toolkit/bin/nvcc"
chmod +x "$toolkit/bin/nvcc"
cat > MODULE.bazel <<M
module(name = "component_dlls_query")

bazel_dep(name = "rules_cuda", version = "0.0.0")
local_path_override(
    module_name = "rules_cuda",
    path = "../../..",
)

cuda = use_extension("@rules_cuda//cuda:extensions.bzl", "toolchain")
cuda.toolkit(
    name = "cuda",
    toolkit_path = "$toolkit",
)
use_repo(cuda, "cuda")
M
command bazel query --noannounce_rc --output=build "set(@cuda//:curand_lib @cuda//:cudart_lib)" | tee local.txt
[ "$(grep -c 'interface_library = ' local.txt)" = 2 ] || { echo "ERROR: no import libraries in the local toolkit"; exit 1; }
[ "$(grep -c 'system_provided = ' local.txt)" = 2 ] || { echo "ERROR: not system_provided in the local toolkit"; exit 1; }
! grep 'shared_library = ' local.txt || { echo "ERROR: a DLL of the local toolkit is copied"; exit 1; }
command bazel clean --noannounce_rc --expunge
echo "OK: a local toolkit is as before"
