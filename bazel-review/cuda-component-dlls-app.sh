set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
app=tests/integration/component_dlls_app
mkdir $app
cat > $app/MODULE.bazel <<'M'
module(name = "component_dlls_app")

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
    components = ["cccl", "crt", "cudart", "cublas", "cufft", "curand", "nvcc", "nvvm"],
    platforms = ["windows-x86_64"],
    version = "13.4.2",
)
cuda.toolkit(name = "cuda")
use_repo(cuda, "cuda")
M
cat > $app/BUILD.bazel <<'M'
load("@rules_cc//cc:cc_test.bzl", "cc_test")

cc_test(
    name = "cudart",
    srcs = ["cudart.cc"],
    deps = ["@cuda//:cuda_runtime"],
)

cc_test(
    name = "curand",
    srcs = ["curand.cc"],
    deps = ["@cuda//:curand"],
)

cc_test(
    name = "cufft",
    srcs = ["cufft.cc"],
    deps = ["@cuda//:cufft"],
)

cc_test(
    name = "cublas",
    srcs = ["cublas.cc"],
    deps = ["@cuda//:cublas"],
)
M
for lib in cudart:cuda_runtime:cudaRuntimeGetVersion curand:curand:curandGetVersion cufft:cufft:cufftGetVersion; do
  IFS=: read -r name header function <<< "$lib"
  printf '#include <stdio.h>\n#include <%s.h>\nint main() {\n  int version = 0;\n  int status = %s(&version);\n  printf("version %%d\\n", version);\n  return status != 0 || version == 0;\n}\n' "$header" "$function" > $app/$name.cc
done
cat > $app/cublas.cc <<'M'
#include <cublas_v2.h>
#include <stdio.h>
int main() {
  int major = 0;
  cublasStatus_t status = cublasGetProperty(MAJOR_VERSION, &major);
  printf("version %d\n", major);
  return status != CUBLAS_STATUS_SUCCESS || major == 0;
}
M
cp .bazelversion $app/
cd $app
where.exe curand64_10.dll cudart64_13.dll 2>&1 || true

code=0
run test --keep_going --test_output=all //... || code=$?
[ "$code" = 3 ] || { echo "ERROR: exit code $code without the fix, not 3"; exit 1; }
for test in cudart curand cufft cublas; do
  ! grep version bazel-testlogs/$test/test.log || { echo "ERROR: $test starts without the fix"; exit 1; }
done
echo "OK: no test starts without the fix"
(cd ../../.. && git apply "$patches/cuda-component-dlls-fix.patch")
run test --test_output=all //...
ls -l bazel-bin/ | grep -i dll
echo "OK: all four tests pass with the fix"
