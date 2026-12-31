# Build scripts that may not use host paths get an empty PKG_CONFIG_LIBDIR.
name=rules-rust-pkg-config-hb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
source "$bench/rules-rust-crates.sh"
package=//test/cargo_build_script/nonhermetic_system_paths
rules="$PWD"
project="$RUNNER_TEMP/project"
llvm=--extra_toolchains=@llvm//toolchain:all
sudo apt-get install -y -q zlib1g-dev pkg-config > /dev/null
echo "host zlib $(pkg-config --modversion zlib), pkg-config $(pkg-config --version)"

write_module "$project" "$rules"
cc_crate 1.16.0 7739e4728d64ba8d226aaa7b43327ae0f9c96845bd55e846e2611132900b3be4
crate pkg-config 0.3.34 f6b464fbc74e149a392436b17d523f769e057cb6877f6a5c4618bc6f11800548 <<'B'
load("@rules_rust//rust:defs.bzl", "rust_library")
rust_library(
    name = "pkg_config",
    srcs = glob(["src/**/*.rs"]),
    edition = "2021",
    visibility = ["//visibility:public"],
)
B
crate vcpkg 0.2.15 accd4ea62f7bb7a82fe23066fb0957d48ef677f6eeb8215f372f52e48bb32426 <<'B'
load("@rules_rust//rust:defs.bzl", "rust_library")
rust_library(
    name = "vcpkg",
    srcs = glob(["src/**/*.rs"]),
    edition = "2015",
    visibility = ["//visibility:public"],
)
B
crate libz-sys 1.1.33 fee3f59f4321dab0c78d828942e7aa09d0bd8ad6e78a501977e6bf3d02938045 <<'B'
load("@rules_rust//cargo:defs.bzl", "cargo_build_script")
load("@rules_rust//rust:defs.bzl", "rust_library")
cargo_build_script(
    name = "build_script",
    srcs = ["build.rs"],
    data = ["src/smoke.c"] + glob(["src/zlib/**"]),
    edition = "2018",
    links = "z",
    deps = [
        "@cc-1.16.0//:cc",
        "@pkg-config-0.3.34//:pkg_config",
        "@vcpkg-0.2.15//:vcpkg",
    ],
)
rust_library(
    name = "libz_sys",
    srcs = ["src/lib.rs"],
    edition = "2018",
    visibility = ["//visibility:public"],
    deps = [":build_script"],
)
B
cat > "$project/BUILD.bazel" <<'B'
load("@rules_rust//rust:defs.bzl", "rust_binary")

rust_binary(
    name = "main",
    srcs = ["main.rs"],
    deps = ["@libz-sys-1.1.33//:libz_sys"],
)
B
cat > "$project/main.rs" <<'B'
fn main() {
    let version = unsafe { std::ffi::CStr::from_ptr(libz_sys::zlibVersion()) };
    println!("zlib {}", version.to_str().unwrap());
}
B

# zlib_of WHAT EXPECTED: whether the binary loads the zlib of the host or has its own.
zlib_of() {
  local zlib=bundled
  if ldd bazel-bin/main | grep libz.so; then zlib=host; fi
  result "$1" "$zlib" "$2"
}

apply test
must_fail "denied test without the fix" 3 'Expected "", but got "<unset>"' \
  test --test_output=errors "$package:denied_pkg_config_libdir_test"
cd "$project"
hint='allow_build_script_to_detect_nonhermetic_paths = True on the cargo_build_script target'
must_fail "libz-sys without the fix, compiler of the host" 1 "$hint" build --verbose_failures //:main
must_fail "libz-sys without the fix, llvm" 1 "$hint" build --verbose_failures $llvm //:main
cd "$rules"

apply fix
must_pass "build script tests with the fix" test --keep_going --test_output=errors \
  "$package:nonhermetic_system_paths_test_suite" //test/cargo_build_script/... //cargo/...
cd "$project"
must_pass "libz-sys with the fix, compiler of the host" run //:main
zlib_of "zlib with the fix, compiler of the host" host
must_pass "libz-sys with the fix, llvm" run $llvm //:main
zlib_of "zlib with the fix, llvm" bundled
bazel $startup shutdown
cd "$rules"
finish
