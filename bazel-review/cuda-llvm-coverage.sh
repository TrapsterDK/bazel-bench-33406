set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
app=tests/integration/llvm_coverage_app
mkdir $app
cat > $app/MODULE.bazel <<'M'
module(name = "llvm_coverage_app")

bazel_dep(name = "rules_cc", version = "0.2.14")
bazel_dep(name = "rules_cuda", version = "0.0.0")
local_path_override(
    module_name = "rules_cuda",
    path = "../../..",
)

cuda = use_extension("@rules_cuda//cuda:extensions.bzl", "toolchain")
cuda.redist_json(
    name = "cuda_redist",
    components = ["cccl", "crt", "cudart", "culibos", "nvcc", "nvvm"],
    platforms = ["linux-x86_64"],
    version = "13.4.2",
)
cuda.toolkit(name = "cuda")
use_repo(cuda, "cuda")
M
cat > $app/BUILD.bazel <<'M'
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_cuda//cuda:defs.bzl", "cuda_library")

cuda_library(
    name = "host",
    srcs = ["host.cu"],
)

cc_test(
    name = "test",
    srcs = ["test.cc"],
    deps = [":host"],
)
M
cat > $app/host.cu <<'M'
__global__ void kernel(int *out) { *out = 1; }

int pick(bool reached) {
  if (reached) {
    return 0;
  }
  return 1;
}
M
printf 'int pick(bool reached);\nint main() { return pick(true); }\n' > $app/test.cc
cp .bazelversion $app/
cd $app

llvm=$(ls -d /usr/lib/llvm-*/bin | sort -V | tail -n 1)
"$llvm/clang" --version
export CC=$llvm/clang CXX=$llvm/clang++ BAZEL_LLVM_COV=$llvm/llvm-cov BAZEL_LLVM_PROFDATA=$llvm/llvm-profdata
export GCOV=$llvm/llvm-profdata

report() {
  run coverage --experimental_use_llvm_covmap --combined_report=lcov --instrumentation_filter=^// \
    --@rules_cuda//cuda:compiler=nvcc --nocache_test_results --subcommands=pretty_print --test_output=errors //:test > "$1.log" 2>&1 ||
    { tail -n 80 "$1.log"; exit 1; }
  grep -m 1 -A 40 CudaCompile "$1.log" || true
  echo "== $1: test report"
  cat bazel-testlogs/test/coverage.dat
  echo "== $1: combined report"
  cat bazel-out/_coverage/_coverage_report.dat
  echo "== $1: files in the coverage map"
  strings -n 6 bazel-bin/_objs/host/host*.o | grep -E 'cudafe1|host\.cu' | sort -u || true
}

report base
if grep -q 'SF:.*host\.cu$' bazel-out/_coverage/_coverage_report.dat; then
  echo "RESULT: host.cu is in the report without a change"
else
  echo "RESULT: host.cu is not in the report"
fi
(cd ../../.. && git apply "$patches/cuda-llvm-coverage-keep.patch")
report keep
if grep -q 'SF:.*host\.cu$' bazel-out/_coverage/_coverage_report.dat; then
  echo "RESULT: host.cu is in the report with --keep"
else
  echo "RESULT: --keep alone does not put host.cu in the report"
fi
