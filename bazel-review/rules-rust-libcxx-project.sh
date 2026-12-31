# write_project DIR RULES_RUST: a workspace whose build script compiles C++ and picks the C++
# standard library as the cc crate does on Linux: CXXSTDLIB, or stdc++ if it is unset.
write_project() {
  mkdir "$1"
  cat > "$1/MODULE.bazel" <<B
bazel_dep(name = "llvm", version = "0.8.28")
bazel_dep(name = "rules_rust", version = "0.0.0")
local_path_override(module_name = "rules_rust", path = "$2")

register_toolchains("@llvm//toolchain:all")

rust = use_extension("@rules_rust//rust:extensions.bzl", "rust")
rust.toolchain(edition = "2021")
use_repo(rust, "rust_toolchains")
register_toolchains("@rust_toolchains//:all")
B
  cat > "$1/BUILD.bazel" <<'B'
load("@rules_rust//cargo:defs.bzl", "cargo_build_script")
load("@rules_rust//rust:defs.bzl", "rust_binary")

cargo_build_script(
    name = "build_script",
    srcs = ["build.rs"],
    data = ["hello.cc"],
)

rust_binary(
    name = "main",
    srcs = ["main.rs"],
    deps = [":build_script"],
)
B
  cat > "$1/hello.cc" <<'B'
#include <string>
extern "C" int digits(int x) { return static_cast<int>(std::to_string(x).size()); }
B
  cat > "$1/build.rs" <<'B'
use std::{env, process::Command};

fn run(tool: &str, flags: &str, args: &[&str]) {
    let status = Command::new(env::var(tool).unwrap())
        .args(env::var(flags).unwrap_or_default().split_whitespace())
        .args(args)
        .status()
        .unwrap();
    assert!(status.success(), "{tool} failed");
}

fn main() {
    let out = env::var("OUT_DIR").unwrap();
    let object = format!("{out}/hello.o");
    let archive = format!("{out}/libhello.a");
    run("CXX", "CXXFLAGS", &["-c", "hello.cc", "-o", &object]);
    run("AR", "NO_FLAGS", &["rcs", &archive, &object]);
    println!("cargo:rustc-link-search=native={out}");
    println!("cargo:rustc-link-lib=static=hello");
    let stdlib = env::var("CXXSTDLIB").unwrap_or("stdc++".to_owned());
    println!("cargo:rustc-link-lib={stdlib}");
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
