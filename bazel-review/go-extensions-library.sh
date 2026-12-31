source "$(dirname "$0")/small-fixes/common.sh"

document() {
  cat >>go/BUILD.bazel <<EOF

starlark_doc_extract(
    name = "extensions_doc",
    src = "extensions.bzl",
    deps = [$1],
)
EOF
}

use
document ''
must_fail 'missing bzl_library' b build //go:extensions_doc

use
document '":extensions"'
must_fail "target '//go:extensions' does not exist" b build //go:extensions_doc

use go-extensions
document '":extensions"'
must_pass b build //go:extensions_doc
must_pass grep -a -c go_sdk bazel-bin/go/extensions_doc.binaryproto
