# Workspaces that use released crates. write_module DIR RULES_RUST starts one, crate NAME VERSION
# SHA256 adds a crate from crates.io and reads its BUILD file from standard input.
write_module() {
  mkdir "$1"
  module="$1/MODULE.bazel"
  cat > "$module" <<B
bazel_dep(name = "llvm", version = "0.8.28")
bazel_dep(name = "rules_rust", version = "0.0.0")
local_path_override(module_name = "rules_rust", path = "$2")

rust = use_extension("@rules_rust//rust:extensions.bzl", "rust")
rust.toolchain(edition = "2021")
use_repo(rust, "rust_toolchains")
register_toolchains("@rust_toolchains//:all")

http_archive = use_repo_rule("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")
B
  crate shlex 2.0.1 f8fadd59c855ef2080decdef8ff161eb6661b86933c9d82e5ba29dc602a55aba <<'B'
load("@rules_rust//rust:defs.bzl", "rust_library")
rust_library(
    name = "shlex",
    srcs = glob(["src/**/*.rs"]),
    crate_features = ["default", "std"],
    edition = "2018",
    visibility = ["//visibility:public"],
)
B
  crate find-msvc-tools 0.1.18 4bdf85a5bc8b49a7a104626cda0d7687a65acf630529b5486b88f92a0d1160c1 <<'B'
load("@rules_rust//rust:defs.bzl", "rust_library")
rust_library(
    name = "find_msvc_tools",
    srcs = glob(["src/**/*.rs"]),
    edition = "2021",
    visibility = ["//visibility:public"],
)
B
}

crate() {
  {
    echo
    echo "http_archive("
    echo "    name = \"$1-$2\","
    echo "    sha256 = \"$3\","
    echo "    strip_prefix = \"$1-$2\","
    echo "    type = \"tar.gz\","
    echo "    url = \"https://static.crates.io/crates/$1/$1-$2.crate\","
    echo '    build_file_content = """'
    cat
    echo '""",'
    echo ")"
  } >> "$module"
}

cc_crate() {
  crate cc "$1" "$2" <<'B'
load("@rules_rust//rust:defs.bzl", "rust_library")
rust_library(
    name = "cc",
    srcs = glob(["src/**/*.rs"]),
    compile_data = glob(["src/*.c", "src/*.cpp"], allow_empty = True),
    edition = "2021",
    visibility = ["//visibility:public"],
    deps = [
        "@find-msvc-tools-0.1.18//:find_msvc_tools",
        "@shlex-2.0.1//:shlex",
    ],
)
B
}
