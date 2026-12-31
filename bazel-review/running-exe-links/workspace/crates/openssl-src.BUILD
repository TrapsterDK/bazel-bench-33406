load("@rules_rust//rust:defs.bzl", "rust_library")

rust_library(
    name = "openssl-src",
    srcs = ["src/lib.rs"],
    compile_data = ["openssl"],
    edition = "2021",
    # The default is the absolute path of the sandbox, which differs from build to build.
    rustc_env = {"CARGO_MANIFEST_DIR": "external/openssl-src"},
    visibility = ["//visibility:public"],
    deps = ["@cc"],
)
