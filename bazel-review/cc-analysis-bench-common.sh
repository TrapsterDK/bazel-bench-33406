# Sourced from the module to analyse. Copies the project and rules_cc once per variant.
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$RUNNER_TEMP/work"
export USE_BAZEL_VERSION=9.4.0
mkdir "$work"
git init -q "$work/rules_cc"
git -C "$work/rules_cc" fetch -q --depth=1 https://github.com/bazelbuild/rules_cc cda37247c8626c2d5156aeb6eb29e39d26697a16
git -C "$work/rules_cc" checkout -q FETCH_HEAD
for variant in base same args plain; do
  cp -r "$work/rules_cc" "$work/rules_cc-$variant"
  git checkout-index -a --prefix="$work/ws-$variant/"
done
git -C "$work/rules_cc-args" apply "$bench/cc-args-once.patch"
git -C "$work/rules_cc-plain" apply "$bench/cc-plain-string-fix.patch"
nproc; free -g; df -h "$work"

# query VARIANT COMMAND ARGS...
query() {
  local variant="$1" command="$2"
  shift 2
  (cd "$work/ws-$variant/${BENCH_SUBDIR:-}" && bazel --nohome_rc --output_base="$work/ob-$variant" \
    --host_jvm_args=-Xmx8g "$command" --noannounce_rc --color=no --curses=no --lockfile_mode=update \
    --override_module=rules_cc="$work/rules_cc-$variant" "$@")
}
count_toolchains() {
  query base cquery 'kind("cc_toolchain_config rule", deps(//...))' > "$work/toolchains"
  echo "configured cc_toolchain_config targets: $(sort -u "$work/toolchains" | wc -l)"
  stop base
}
stop() { bazel --nohome_rc --output_base="$work/ob-$1" --host_jvm_args=-Xmx8g shutdown; }
