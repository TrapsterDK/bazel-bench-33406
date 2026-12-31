source "$(dirname "$0")/b12-common.sh" jest

flags=(--instrument_test_targets --nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then
  # Bazel cannot start a test with coverage on Windows before 8.5.0 (bazelbuild/bazel#26927).
  export USE_BAZEL_VERSION=8.9.0
  # rules_jest updates the lockfile for Bazel 8 in its CI too.
  flags+=(--enable_runfiles --lockfile_mode=update)
fi

# rules_js links packages as directories only if bazel_features says that Bazel can. Before 1.43.0 it
# says so for Bazel 9 only, and Bazel 8 on Windows then makes file links to later directories.
workspace() {
  cd e2e/coverage
  if [[ $RUNNER_OS == Windows ]]; then
    printf '\nbazel_dep(name = "bazel_features", version = "1.43.0")\n' >>MODULE.bazel
  fi
}

executed() {
  tr -d '\r' <"bazel-testlogs/$1/coverage.dat" >report.txt
  cat report.txt
  grep -qx "FNDA:1,$2" report.txt || { echo "$2() not reported as executed"; return 1; }
}

# On Windows the fs patches of rules_js are off, so babel-plugin-istanbul, the default provider,
# resolves each source to its real path outside rootDir and skips it. That is so for every
# jest_test, also on the base. The v8 provider keeps the path that Jest loaded.
provider() {
  if [[ $RUNNER_OS == Windows ]]; then
    printf '\nmodule.exports.coverageProvider = "%s";\n' "$1" | tee -a jest.config.js >>alias.jest.config.js
  fi
}

if [[ $RUNNER_OS == Windows ]]; then
  use coverage-alias-imports.test
  workspace
  must_pass b coverage "${flags[@]}" //:cov_jest_lib
  must_fail 'foobar\(\) not reported' executed cov_jest_lib foobar
  if [[ -s report.txt ]]; then echo 'WRONG: the report of babel is not empty'; exit 1; fi
  echo 'RESULT base, babel, relative import: empty report'

  # The same without resolving first-party sources, to prove the cause.
  cat >>jest.config.js <<'EOF'
const fs = require("fs");
const real = fs.realpathSync;
fs.realpathSync = Object.assign((file, ...args) => {
  const result = real(file, ...args);
  return /node_modules/.test(result) ? result : file;
}, real);
EOF
  must_pass b coverage "${flags[@]}" //:cov_jest_lib
  must_pass executed cov_jest_lib foobar
  echo 'RESULT base, babel without realpath, relative import: reported'
fi

use coverage-alias-imports.test
workspace
provider v8
must_pass b coverage "${flags[@]}" //:cov_jest_lib
must_pass executed cov_jest_lib foobar
must_fail 'same module' b coverage "${flags[@]}" //:cov_jest_alias
must_pass b coverage "${flags[@]}" //:cov_jest_linked
must_fail 'linked\(\) not reported' executed cov_jest_linked linked
echo 'RESULT base: relative import reported, alias and package name not'

use coverage-alias-imports
workspace
provider v8
must_pass b coverage "${flags[@]}" //:cov_jest_alias //:cov_jest_linked
must_pass executed cov_jest_alias foobar
must_pass executed cov_jest_linked linked
echo 'RESULT with the change: alias and package name reported'

if [[ $RUNNER_OS != Windows ]]; then
  must_pass ./test.sh
  cd ../smoke_jest_29
  must_pass ./test.sh
  cd "$root"
  must_pass b test --test_output=errors //...
fi
