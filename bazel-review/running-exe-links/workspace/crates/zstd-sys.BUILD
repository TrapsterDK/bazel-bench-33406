load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "zstd-sys",
    build_deps = ["@cc", "@pkg-config"],
    crate_features = ["legacy", "zdict_builder"],
    directory = "zstd",
    edition = "2018",
    links = "zstd",
)
