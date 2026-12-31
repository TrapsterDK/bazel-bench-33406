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
  if [[ $RUNNER_OS == Linux && $ruby != jruby* ]]; then
    use
    platform
    cd examples/gem
    echo "$ruby" >.ruby-version
    must_pass "${cross[@]}"
    find -L "$(b info output_path 2>/dev/null)" -path '*vendor/bundle*' -name '*.so' -exec file -L {} + | sed -n 1,3p
  fi

  # The previous version of the change rejects a universal Ruby.
  use native-gem-platform.before
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_fail 'got: \[false, false, false\]' b test --test_output=errors //spec:check_platform

  use native-gem-platform
  platform
  cd examples/gem
  echo "$ruby" >.ruby-version
  if [[ $RUNNER_OS == Linux && $ruby != jruby* ]]; then
    must_fail 'installed for x86_64-linux, but the target platform is aarch64' "${cross[@]}"
  fi
  must_pass b build @bundle//:bundle
  must_pass b test --nocache_test_results --test_output=errors ...
done

if [[ $RUNNER_OS == macOS ]]; then
  echo "=== the Ruby of macOS"
  mkdir -p /tmp/gems/ruby/2.6.0/extensions/universal-darwin/2.6.0/json-2.9.1
  check() { /usr/bin/ruby ruby/private/bundle_install/check_platform.rb /tmp/gems /tmp/marker "$@"; }
  /usr/bin/ruby -rrbconfig -e 'puts RbConfig::CONFIG.values_at("arch", "ARCH_FLAG")'
  use native-gem-platform.before
  must_fail 'installed for universal-darwin' check 'aarch64|arm64' darwin
  use native-gem-platform
  must_pass check 'aarch64|arm64' darwin
  must_pass check 'x86_64|x64' darwin
  must_fail 'installed for universal-darwin' check 'x86_64|x64' linux
fi
