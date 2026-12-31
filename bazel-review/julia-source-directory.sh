set -euo pipefail
. ../bench/bazel-review/julia-test-then-fix.sh

if [ "$RUNNER_OS" = Linux ]; then
  scratch=julia/private/tests/scratch_standalone
  mkdir $scratch
  cat > $scratch/reader.jl <<'EOF'
module reader
const DIRECTORY = @__DIR__
function julia_main()::Cint
    println("standalone: ", DIRECTORY, " exists: ", isdir(DIRECTORY))
    return 0
end
end
EOF
  cat > $scratch/BUILD.bazel <<'EOF'
load("//julia:julia_binary.bzl", "julia_binary")
load("//julia:julia_standalone_binary.bzl", "julia_standalone_binary")

julia_binary(
    name = "reader",
    srcs = ["reader.jl"],
)

julia_standalone_binary(
    name = "standalone",
    binary = ":reader",
)
EOF
  standalone_prints() {
    run run //$scratch:standalone > standalone.log 2>&1 || { tail -n 60 standalone.log; exit 1; }
    grep "^standalone: " standalone.log
    grep -q "^standalone: .* exists: $1" standalone.log || { echo "ERROR: expected exists: $1"; exit 1; }
    rm standalone.log
  }
  echo "== standalone binary without the fix"
  standalone_prints false
  fails_then_passes julia-source-directory //julia/private/tests/precompile:source_directory_test "isdir(source_directory.DIRECTORY)"
  echo "== standalone binary with the fix"
  standalone_prints true
  rm -r $scratch
else
  git apply "$patches/julia-source-directory-test.patch" "$patches/julia-source-directory-fix.patch"
fi

echo "== lookup with pathof"
cp julia/private/tests/precompile/BUILD.bazel BUILD.saved
cat >> julia/private/tests/precompile/BUILD.bazel <<'EOF'

julia_test(
    name = "scratch_pathof_test",
    srcs = ["scratch_pathof_test.jl"],
    deps = [":source_directory"],
)
EOF
cat > julia/private/tests/precompile/scratch_pathof_test.jl <<'EOF'
using source_directory
using Test

println(
    "library: ",
    source_directory.DIRECTORY,
    " exists: ",
    isdir(source_directory.DIRECTORY),
)
@test isfile(joinpath(dirname(pathof(source_directory)), "source_directory.txt"))
EOF
run test --test_output=all //julia/private/tests/precompile:scratch_pathof_test
mv BUILD.saved julia/private/tests/precompile/BUILD.bazel
rm julia/private/tests/precompile/scratch_pathof_test.jl

run test --test_output=errors //...
run test --test_output=errors --//julia/settings:version=1.10.10 //julia/private/tests/...
