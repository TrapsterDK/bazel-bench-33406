load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "harfbuzz-sys",
    build_deps = ["@cc", "@pkg-config"],
    crate_features = ["bundled"],
    directory = "harfbuzz",
    edition = "2021",
    links = "harfbuzz",
)
