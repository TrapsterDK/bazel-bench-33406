# Does building a plain Dart target fetch rules_flutter? rules_flutter comes from a file registry as
# an archive, as a user gets it: with a local override Bazel would always fetch it for its MODULE.bazel.
. "$(dirname "$0")/held16-common.sh"
source="$PWD"
work="$RUNNER_TEMP/flutter"
mkdir "$work"

# check NAME yes|no: builds the app against the checkout as it is now.
check() {
  local name="$1" version="99.0.0-$1" found=no
  local module="$work/registry-$name/modules/rules_flutter/$version" app="$work/$name"
  mkdir -p "$module" "$app/bin"
  echo '{}' > "$work/registry-$name/bazel_registry.json"
  tar --exclude=./.git --transform='s,^\.,src,S' -czf "$work/$name.tar.gz" -C "$source" .
  sed "0,/^    name = \"rules_flutter\",/s//&\n    version = \"$version\",/" "$source/MODULE.bazel" > "$module/MODULE.bazel"
  grep -q "$version" "$module/MODULE.bazel"
  echo "{\"url\": \"file://$work/$name.tar.gz\", \"integrity\": \"sha256-$(openssl dgst -sha256 -binary "$work/$name.tar.gz" | base64)\", \"strip_prefix\": \"src\"}" > "$module/source.json"
  cd "$app"
  echo 9.3.3 > .bazelversion
  cat > MODULE.bazel <<M
bazel_dep(name = "rules_dart", version = "0.13.0")
bazel_dep(name = "rules_flutter", version = "$version")

dart = use_extension("@rules_dart//dart:extensions.bzl", "dart")
dart.toolchain(dart_version = "3.13.7")
use_repo(dart, "dart_toolchains")

register_toolchains("@dart_toolchains//:all")

pub = use_extension("@rules_dart//dart/pub:extensions.bzl", "pub")
pub.package(
    name = "path",
    sha256 = "75cca69d1490965be98c73ceaea117e8a04dd21217b37b292c9ddbec0d955bc5",
    version = "1.9.1",
)
use_repo(pub, "path")
M
  cat > BUILD.bazel <<'M'
load("@rules_dart//dart:defs.bzl", "dart_binary")

dart_binary(
    name = "dart_only",
    main = "bin/main.dart",
    deps = ["@path"],
)
M
  printf "import 'package:path/path.dart' as p;\n\nvoid main() => print(p.join('a', 'b'));\n" > bin/main.dart
  startup="--nohome_rc --output_base=$work/ob-$name"
  must_pass "build of a Dart target, $name" build --registry="file://$work/registry-$name" --registry=https://bcr.bazel.build //:dart_only
  [ ! -e "$work/ob-$name/external/rules_flutter+" ] || found=yes
  ls "$work/ob-$name/external" | grep rules_flutter || true
  if [ "$found" = "$2" ]; then result "rules_flutter fetched, $name" "$found" ok; else result "rules_flutter fetched, $name" "$found, expected $2" bad; fi
  bazel $startup shutdown
  cd "$source"
}

check base yes
git apply "$bench/flutter-go-router-lock.patch"
check fix no

# The repository's own checks of the changed files.
startup="--nohome_rc"
must_pass "guard and codegen tests with the fix" test //tools/bzl_deps_guard/... //codegen/...
exit "$status"
