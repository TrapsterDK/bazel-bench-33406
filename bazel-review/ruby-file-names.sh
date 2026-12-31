source "$(dirname "$0")/ruby/common.sh"

platform() {
  mkdir lane
  cat >lane/BUILD <<'EOF'
platform(
    name = "windows",
    constraint_values = ["@platforms//os:windows", "@platforms//cpu:x86_64"],
    visibility = ["//visibility:public"],
)
EOF
}
linux_ruby='@@+ruby+ruby_x86_64_linux//'

names() {
  local out
  out=$(b cquery --host_platform=//lane:windows --platforms=//lane:windows --output=starlark \
    --starlark:expr='[" ".join(["names:", v.ruby.basename, v.gem.basename]) for k, v in providers(target).items() if k.endswith("ToolchainInfo")][0]' \
    "$linux_ruby:toolchain") || return
  echo "$out"
  [[ "$(tr -d '\r' <<<"$out")" == "names: ruby gem" ]]
}

use bundler-script
platform
must_fail '^names: ruby\.exe gem\.cmd' names
must_fail 'missing input file.*ruby\.exe' b build --platforms=//lane:windows "$linux_ruby:ruby_file"

use cross-platform-ruby-file
platform
must_pass names
must_pass b build --platforms=//lane:windows "$linux_ruby:ruby_file"
must_pass b test --test_output=errors //ruby/tests:all

for ruby in 4.0.7 jruby-10.1.2.0; do
  cd "$root/examples/gem"
  echo "$ruby" >.ruby-version
  must_pass b test --test_output=errors ...
done
