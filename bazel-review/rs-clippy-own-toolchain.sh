# On hermeticbuild/rules_rs#435: a build that runs no Clippy must not fetch the Clippy repository.
source "$(dirname "$0")/held-issues-common.sh" rs

# As in the CI of rules_rs.
git config --global --add url."https://github.com/".insteadOf "ssh://git@github.com/"
git config --global --add url."https://github.com/".insteadOf "git@github.com:"

demo=//workspace_path_dependency:workspace_path_demo

fetched() {
  local external
  external=$(b info output_base 2>/dev/null)/external
  # Without the compiler repository the path is wrong, not Clippy absent.
  [[ -n $(find "$external/" -maxdepth 1 -name '*+rustc_linux_*' ! -name '*.marker') ]] || { echo "no rustc repository in $external"; return 2; }
  find "$external/" -maxdepth 1 -name '*+clippy_*' ! -name '*.marker' | while read -r repo; do du -sh "$repo/"; done
}

plain_build() {
  must_pass b clean --expunge
  must_pass b build "$demo"
  clippy=$(fetched) || { echo "WRONG: $clippy"; exit 1; }
}

use
cd test
plain_build
[[ -n $clippy ]] || { echo "WRONG: base doesn't fetch Clippy"; exit 1; }
echo "RESULT: base fetches Clippy for a plain rust_binary: $clippy"

use clippy-own-toolchain.test
must_fail 'targets_1_92_0(_bootstrap)?_clippy' b test //rs/toolchains/tests:all
echo "RESULT: the new toolchain tests fail without the change"

use clippy-own-toolchain
cd test
must_fail 'NoneType' b test //:clippy_rustc_lib_test
echo "RESULT: the old clippy_rustc_lib_test reads the removed driver and needs its update"

use clippy-own-toolchain.test clippy-own-toolchain
cd test
plain_build
[[ -z $clippy ]] || { echo "WRONG: still fetched: $clippy"; exit 1; }
echo "RESULT: with the change the same build fetches no Clippy"

must_pass b build "${demo}_clippy_test"
[[ -n $(fetched) ]] || { echo "WRONG: Clippy ran without its repository"; exit 1; }
must_fail 'println' b build --@rules_rust//rust/settings:clippy_flag=-Dclippy::print_stdout "${demo}_clippy_test"
echo "RESULT: Clippy still runs and still reports a lint"

must_pass b test //:clippy_rustc_lib_test //:rustfmt_rustc_lib_test //miri/... //workspace_path_dependency/... //visibility/...
must_pass b query 'deps(@rust_1_85_toolchains//...)'
must_pass b test --extra_toolchains=@rust_1_85_toolchains//... //unversioned_path_dependency:unversioned_path_demo_test
cd ..
must_pass b test //rs/toolchains/tests/...
must_pass b test //...
echo "RESULT: the tests of rules_rs pass with the change"
