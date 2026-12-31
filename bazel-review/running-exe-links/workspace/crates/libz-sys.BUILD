load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "libz-sys",
    build_deps = ["@cc", "@pkg-config", "@vcpkg"],
    crate_features = ["libc", "static", "stock-zlib"],
    directory = "src/zlib",
    edition = "2018",
    links = "z",
    deps = ["@libc"],
)
