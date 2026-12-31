set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD

# new_app <directory> <CUDA version> <components>
new_app() {
  mkdir "$root/tests/integration/$1"
  cd "$root/tests/integration/$1"
  cp "$root/.bazelversion" .
  cat > MODULE.bazel <<M
module(name = "$1")

bazel_dep(name = "platforms", version = "0.0.6")
bazel_dep(name = "rules_cc", version = "0.2.14")
bazel_dep(name = "rules_cuda", version = "0.0.0")
local_path_override(
    module_name = "rules_cuda",
    path = "../../..",
)

cuda = use_extension("@rules_cuda//cuda:extensions.bzl", "toolchain")
cuda.redist_json(
    name = "cuda_redist",
    components = [$(printf '"%s", ' $3)],
    platforms = ["windows-x86_64"],
    version = "$2",
)
cuda.toolkit(name = "cuda")
use_repo(cuda, "cuda")
M
  echo 'load("@rules_cc//cc:cc_test.bzl", "cc_test")' > BUILD.bazel
}

# new_test <name> <header> <call that sets version> <other deps>. The test passes if the program starts:
# without a driver, the call itself may return an error.
new_test() {
  printf '#include <stdio.h>\n#include <%s.h>\nint main() {\n  int version = 0;\n  int status = (int)%s;\n  printf("started, status %%d, version %%d\\n", status, version);\n  return 0;\n}\n' "$2" "$3" > "$1.cc"
  printf '\ncc_test(\n    name = "%s",\n    srcs = ["%s.cc"],\n    deps = ["@cuda//:cuda_runtime"%s],\n)\n' "$1" "$1" "$4" >> BUILD.bazel
}

# fails_to_start <test>...
fails_to_start() {
  local code=0 test
  run test --keep_going --test_output=all //... || code=$?
  [ "$code" = 3 ] || { echo "ERROR: exit code $code without the fix, not 3"; exit 1; }
  for test in "$@"; do
    [ -e "bazel-testlogs/$test/test.log" ] || { echo "ERROR: $test didn't run"; exit 1; }
    ! grep started "bazel-testlogs/$test/test.log" || { echo "ERROR: $test starts without the fix"; exit 1; }
  done
  echo "OK: $* build but don't start without the fix"
}

where.exe curand64_10.dll cudart64_12.dll nvrtc-builtins64_134.dll 2>&1 || true

# Before CUDA 13, cudart.lib needs cudart64_12.dll. Since then it loads the runtime of the driver.
new_app cudart_dll_app 12.6.3 "cccl cudart nvcc"
new_test cudart cuda_runtime 'cudaRuntimeGetVersion(&version)' ''
fails_to_start cudart

new_app component_dlls_app 13.4.2 "cccl crt cudart cublas cufft curand cusolver cusparse npp nvcc nvjitlink nvjpeg nvrtc nvvm"
new_test curand curand 'curandGetVersion(&version)' ', "@cuda//:curand"'
new_test cufft cufft 'cufftGetVersion(&version)' ', "@cuda//:cufft"'
new_test cublas cublas_v2 'cublasGetProperty(MAJOR_VERSION, &version)' ', "@cuda//:cublas"'
cat > nvrtc.cc <<'M'
#include <nvrtc.h>
#include <stdio.h>
int main() {
  const char *source =
      "extern \"C\" __global__ void kernel(float *x) { *x = sinf(*x) + threadIdx.x; }";
  nvrtcProgram program;
  nvrtcResult result = nvrtcCreateProgram(&program, source, "kernel.cu", 0, nullptr, nullptr);
  if (result == NVRTC_SUCCESS) result = nvrtcCompileProgram(program, 0, nullptr);
  printf("started, compile result: %s\n", nvrtcGetErrorString(result));
  char log[4096] = "";
  size_t size = 0;
  if (nvrtcGetProgramLogSize(program, &size) == NVRTC_SUCCESS && size <= sizeof(log)) nvrtcGetProgramLog(program, log);
  puts(log);
  return result != NVRTC_SUCCESS;
}
M
printf '\ncc_test(\n    name = "nvrtc",\n    srcs = ["nvrtc.cc"],\n    deps = ["@cuda//:nvrtc"],\n)\n' >> BUILD.bazel
fails_to_start curand cufft cublas nvrtc

(cd "$root" && git apply "$patches/cuda-component-dlls-fix.patch")
# This goes first: a DLL copied by an earlier build would stay next to the test.
template=$root/cuda/private/templates/BUILD.nvrtc
cp "$template" "$root/../BUILD.nvrtc"
sed -i '/":nvrtc_builtins_lib",/d' "$template"
! cmp -s "$template" "$root/../BUILD.nvrtc" || { echo "ERROR: the builtins are still in the template"; exit 1; }
code=0
run test --test_output=all //:nvrtc || code=$?
[ "$code" = 3 ] || { echo "ERROR: exit code $code without the builtins DLL, not 3"; exit 1; }
[ -e bazel-bin/nvrtc64_130_0.dll ] || { echo "ERROR: no nvrtc64_130_0.dll"; exit 1; }
[ ! -e bazel-bin/nvrtc-builtins64_134.dll ] || { echo "ERROR: the builtins DLL is copied"; exit 1; }
grep -E 'NVRTC_ERROR_BUILTIN_OPERATION_FAILURE|nvrtc-builtins64_134' bazel-testlogs/nvrtc/test.log ||
  { echo "ERROR: nvrtc fails for another reason without the builtins DLL"; exit 1; }
mv "$root/../BUILD.nvrtc" "$template"
echo "OK: nvrtcCompileProgram fails without the builtins DLL"
run shutdown

cd "$root/tests/integration/cudart_dll_app"
run test --test_output=all //...
ls -l bazel-bin/ | grep -i '\.dll$'
echo "OK: cudart 12.6.3 starts with the fix"
run shutdown

cd "$root/tests/integration/component_dlls_app"
run test --test_output=all //...
ls -l bazel-bin/ | grep -i '\.dll$'
[ ! -e bazel-bin/cudart64_13.dll ] || { echo "ERROR: cudart64_13.dll is copied"; exit 1; }
[ -e bazel-bin/nvrtc-builtins64_134.dll ] || { echo "ERROR: no builtins DLL"; exit 1; }
grep 'started, compile result: NVRTC_SUCCESS' bazel-testlogs/nvrtc/test.log
echo "OK: curand, cufft and cublas 13.4.2 start with the fix, and nvrtc compiles a kernel"

# Link the other components too. Their DLLs must be next to the binaries.
mkdir link
echo 'int main() { return 0; }' > link/main.cc
echo 'load("@rules_cc//cc:cc_binary.bzl", "cc_binary")' > link/BUILD.bazel
for lib in cusolver cusparse npp nvjitlink nvjpeg nvrtc; do
  printf '\ncc_binary(\n    name = "%s_app",\n    srcs = ["main.cc"],\n    deps = ["@cuda//:%s"],\n)\n' "$lib" "$lib" >> link/BUILD.bazel
done
run build //link/...
ls -l bazel-bin/link/ | grep -i '\.dll$'
for dll in cusolver64_12 cusparse64_12 nvJitLink_130_0 nvjpeg64_13 nvrtc64_130_0 nvrtc-builtins64_134 \
  nppc64_13 nppial64_13 nppicc64_13 nppidei64_13 nppif64_13 nppig64_13 nppim64_13 nppist64_13 nppisu64_13 nppitc64_13 npps64_13; do
  [ -e "bazel-bin/link/$dll.dll" ] || { echo "ERROR: no $dll.dll"; exit 1; }
done
echo "OK: the other six components link, with their DLLs"
