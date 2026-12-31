load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "libgit2-sys",
    build_deps = ["@cc", "@pkg-config"],
    crate_features = ["vendored"],
    directory = "libgit2",
    edition = "2021",
    links = "git2",
    deps = ["@libc", "@libz-sys"],
)
