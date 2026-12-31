load("@rules_rust//rust:defs.bzl", "rust_library")

rust_library(
    name = "cc",
    srcs = glob(["src/**/*.rs"]),
    compile_data = [
        "src/detect_compiler_family.c",
        "src/detect_cpp_stdlib.cpp",
    ],
    edition = "2021",
    visibility = ["//visibility:public"],
    deps = ["@find-msvc-tools", "@shlex"],
)
