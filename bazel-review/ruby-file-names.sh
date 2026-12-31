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

use bundler-script
platform
must_fail 'ruby\.exe' b build --nobuild --platforms=//lane:windows "$linux_ruby:ruby_file"
must_fail 'ruby\.exe|gem\.cmd' b build --nobuild --platforms=//lane:windows "$linux_ruby:toolchain"

use cross-platform-ruby-file
platform
must_pass b build --nobuild --platforms=//lane:windows "$linux_ruby:ruby_file" "$linux_ruby:toolchain"
must_pass b test --test_output=errors //ruby/tests:all

for ruby in 4.0.7 jruby-10.1.2.0; do
  cd "$root/examples/gem"
  echo "$ruby" >.ruby-version
  must_pass b test --test_output=errors ...
done
