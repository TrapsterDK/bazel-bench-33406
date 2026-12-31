# A normal project: abseil-cpp for the host platform with a rule-based LLVM toolchain.
set -euo pipefail
cat >> MODULE.bazel <<'M'

bazel_dep(name = "llvm", version = "0.8.28")

register_toolchains("@llvm//toolchain:all")
M
git -c user.name=bench -c user.email=bench@localhost commit -qam toolchain
. "$(dirname "$0")/cc-analysis-bench-common.sh"
count_toolchains || true

# The patches must not change a command line.
for variant in base args plain; do
  query "$variant" aquery --output=text 'mnemonic("Cpp.*|Objc.*", //...)' | sort > "$work/aquery-$variant"
  stop "$variant"
  wc -l "$work/aquery-$variant"
done
grep -q CppCompile "$work/aquery-base"
for variant in args plain; do
  cmp "$work/aquery-base" "$work/aquery-$variant" && echo "RESULT actions, $variant: the same as base"
done

python3 "$bench/cc-analysis-bench.py" "$work" 16 16000 //...
