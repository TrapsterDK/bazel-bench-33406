source "$(dirname "$0")/ruby/common.sh"

platform() {
  mkdir "$root/lane"
  cat >"$root/lane/BUILD" <<'EOF'
platform(
    name = "linux_arm64",
    constraint_values = ["@platforms//os:linux", "@platforms//cpu:aarch64"],
    visibility = ["//visibility:public"],
)
EOF
}
cross=(b build --platforms=@rules_ruby//lane:linux_arm64 @bundle//:bundle)

for ruby in 4.0.7 jruby-10.1.2.0; do
  use native-gem-platform.test
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_fail 'check_platform' b test //spec:check_platform
  if [[ $RUNNER_OS == Linux ]]; then
    use
    platform
    cd examples/gem
    echo "$ruby" >.ruby-version
    must_pass "${cross[@]}"
    find -L "$(b info output_path 2>/dev/null)" -path '*vendor/bundle*' -name '*.so' -exec file -L {} + | sed -n 1,3p
  fi

  use native-gem-platform
  platform
  cd examples/gem
  echo "$ruby" >.ruby-version
  if [[ $RUNNER_OS == Linux ]]; then
    if [[ $ruby == jruby* ]]; then
      must_pass "${cross[@]}"
    else
      must_fail 'installed for x86_64-linux, but the target platform is aarch64' "${cross[@]}"
    fi
  fi
  must_pass b build @bundle//:bundle
  must_pass b test --test_output=errors ...
done
