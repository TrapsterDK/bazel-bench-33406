# write_project DIR RULES_RUST: a workspace whose build scripts compile C++ with the cc crate. cc
# 1.6.0 is the last release that always links stdc++ on Linux, later ones ask Clang.
source "$bench/rules-rust-crates.sh"
write_project() {
  write_module "$1" "$2"
  echo 'register_toolchains("@llvm//toolchain:all")' >> "$module"
  cc_crate 1.6.0 f74872d07caf508b30a21f6836e7d7016a2eaf7d9ff4f48deaa58cd8a0407630
  cc_crate 1.16.0 7739e4728d64ba8d226aaa7b43327ae0f9c96845bd55e846e2611132900b3be4
  cat > "$1/BUILD.bazel" <<'B'
load("@rules_rust//cargo:defs.bzl", "cargo_build_script")
load("@rules_rust//rust:defs.bzl", "rust_binary")

[
    [
        cargo_build_script(
            name = "build_script_" + name,
            srcs = ["build.rs"],
            data = ["hello.cc"],
            deps = ["@cc-%s//:cc" % version],
        ),
        rust_binary(
            name = "main_" + name,
            srcs = ["main.rs"],
            deps = [":build_script_" + name],
        ),
    ]
    for name, version in {
        "old_cc": "1.6.0",
        "new_cc": "1.16.0",
    }.items()
]
B
  cat > "$1/hello.cc" <<'B'
#include <string>
extern "C" int digits(int x) { return static_cast<int>(std::to_string(x).size()); }
B
  cat > "$1/build.rs" <<'B'
fn main() {
    cc::Build::new().cpp(true).file("hello.cc").compile("hello");
}
B
  cat > "$1/main.rs" <<'B'
extern "C" {
    fn digits(x: i32) -> i32;
}

fn main() {
    assert_eq!(unsafe { digits(1234) }, 4);
}
B
}
