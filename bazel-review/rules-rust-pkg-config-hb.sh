# Build scripts that may not use host paths get an empty PKG_CONFIG_LIBDIR.
name=rules-rust-pkg-config-hb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
package=//test/cargo_build_script/nonhermetic_system_paths

apply test
must_fail "denied test without the fix" 3 'Expected "", but got "<unset>"' \
  test --test_output=errors "$package:denied_pkg_config_libdir_test"

apply fix
must_pass "build script tests with the fix" test --keep_going --test_output=errors \
  "$package:nonhermetic_system_paths_test_suite" //test/cargo_build_script/... //cargo/...
finish
