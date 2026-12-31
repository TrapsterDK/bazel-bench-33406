load("@rules_rust//cargo:defs.bzl", "cargo_build_script")
load("@rules_rust//rust:defs.bzl", "rust_library")

def sys_crate(name, edition, directory = None, links = None, crate_features = [], build_deps = [], deps = []):
    """A crate whose build script gets its C sources as one source directory."""
    cargo_build_script(
        name = name + "_bs",
        srcs = ["build.rs"],
        crate_features = crate_features,
        crate_root = "build.rs",
        data = [directory] if directory else [],
        edition = edition,
        link_deps = deps,
        links = links,
        deps = build_deps,
    )
    rust_library(
        name = name,
        srcs = native.glob(
            ["lib.rs", "src/**/*.rs"],
            allow_empty = True,
        ),
        crate_features = crate_features,
        edition = edition,
        visibility = ["//visibility:public"],
        deps = deps + [name + "_bs"],
    )
