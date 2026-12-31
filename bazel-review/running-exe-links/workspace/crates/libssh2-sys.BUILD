load("@@//:sys_crate.bzl", "sys_crate")

sys_crate(
    name = "libssh2-sys",
    build_deps = ["@cc", "@pkg-config", "@semver", "@vcpkg"],
    directory = "libssh2",
    edition = "2015",
    links = "ssh2",
    deps = ["@libc", "@libz-sys"] + select({
        "@bazel_tools//src/conditions:windows": [],
        "//conditions:default": ["@@//:openssl_sys"],
    }),
)
