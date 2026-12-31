# The registry must accept the component and give its headers for CUDA 12 and 13.
source "$(dirname "$0")/nodraft/common.sh"
sections=(--no-root --no-none --no-rules --no-components --no-redist --no-redist-multi --no-redist-collision
  --no-redist-version-gate --no-versioned-headers --no-redist-rdc-culibos --no-windows-arm64)
use cuda-profiler-api-test
must_fail 'key "profiler_api" not found in dictionary' bash tests/integration/test_all.sh "${sections[@]}"
result "component without the change" "rejected"
use cuda-profiler-api-test cuda-profiler-api-fix
must_pass bash tests/integration/test_all.sh "${sections[@]}"
result "component with the change" "builds with 12.8.1 and 13.0.1"
must_pass b test --test_output=errors //tests/...
result "//tests/..." "passed"
