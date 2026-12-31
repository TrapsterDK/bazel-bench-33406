set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
image=//julia/private/tests/sysimage:image
cross="--platforms=//julia/private/tests:freebsd_x86_64"

cross_build_fails_with() {
  ! run build $cross $image > cross.log 2>&1 || { echo "ERROR: the cross build worked"; exit 1; }
  tail -n 30 cross.log
  grep -q -- "$1" cross.log || { echo "ERROR: failed for another reason"; exit 1; }
  rm cross.log
}

echo "== cross build without the fix"
cross_build_fails_with JuliaSysimage
fails_then_passes julia-cross-image //julia/private/tests/sysimage:sysimage_cross_platform_test "xpected failure"
echo "== cross build with the fix"
cross_build_fails_with "a system image is built by the target platform's Julia"
run test --test_output=errors //...
run test --test_output=errors --//julia/settings:version=1.10.10 //julia/private/tests/...
