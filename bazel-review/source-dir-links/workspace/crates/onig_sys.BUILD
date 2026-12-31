load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "onig_sys",
    build_deps = ["@cc", "@pkg-config"],
    directory = "oniguruma",
    edition = "2021",
    links = "onig",
)
