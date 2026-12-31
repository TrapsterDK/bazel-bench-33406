# What happens when rules_zig is updated from base to the patch while the Bazel server runs, in a
# project that takes rules_zig as an archive? A build failed until `bazel shutdown` in the
# rules_zig checkout itself.
. "$(dirname "$0")/held16-common.sh"
source="$PWD"
work="$RUNNER_TEMP/zig"
mkdir "$work"
archive() { tar --exclude=./.git --transform='s,^\.,src,S' -czf "$work/$1.tar.gz" -C "$source" .; }
archive base
git apply "$bench/zig-package-host-attrs-fix.patch"
archive fix
git apply -R "$bench/zig-package-host-attrs-fix.patch"

cp -r "$source" "$work/project"
cd "$work/project/e2e/workspace"
cp MODULE.bazel "$work/MODULE.bazel"
use() {
  python3 - "$work" "$1" <<'P'
import base64, hashlib, sys

work, name = sys.argv[1:]
digest = base64.b64encode(hashlib.sha256(open(f"{work}/{name}.tar.gz", "rb").read()).digest()).decode()
old = 'local_path_override(\n    module_name = "rules_zig",\n    path = "../..",\n)'
text = open(f"{work}/MODULE.bazel").read()
assert text.count(old) == 1
new = f"""archive_override(
    module_name = "rules_zig",
    integrity = "sha256-{digest}",
    strip_prefix = "src",
    urls = ["file://{work}/{name}.tar.gz"],
)"""
open("MODULE.bazel", "w").write(text.replace(old, new))
P
}

target=//zig-package-import/...
use base
must_pass "base" build "$target"
use fix
must_pass "first build after the update, same server" build "$target"
must_pass "second build after the update, same server" build "$target"
bazel $startup shutdown
must_pass "build after the update, new server" build "$target"
use base
must_pass "first build after going back, same server" build "$target"
exit "$status"
