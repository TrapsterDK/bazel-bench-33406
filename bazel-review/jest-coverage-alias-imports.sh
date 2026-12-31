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

# Adds JavaScript to both configs.
configure() {
  tee -a jest.config.js >>alias.jest.config.js
}

# On Windows the test checks run with the v8 provider: with babel, the default, the report of every
# jest_test there is empty, also on the base. windows_probe looks for the cause of that.
provider() {
  if [[ $RUNNER_OS == Windows ]]; then
    printf '\nmodule.exports.coverageProvider = "%s";\n' "$1" | configure
  fi
}

# Prints where Jest runs, which first-party paths are resolved, and what it writes as report.
trace() {
  configure <<'EOF'

{
  const fs = require("fs");
  const path = require("path");
  const say = (...args) => fs.writeSync(2, "TRACE " + args.join(" ") + "\n");
  const { COVERAGE_DIR, COVERAGE_OUTPUT_FILE, JS_BINARY__RUNFILES, JS_BINARY__BINDIR } = process.env;
  say("cwd", process.cwd(), "native", fs.realpathSync.native(process.cwd()));
  for (const [k, v] of Object.entries({ COVERAGE_DIR, COVERAGE_OUTPUT_FILE, JS_BINARY__RUNFILES, JS_BINARY__BINDIR })) say(k, v);
  const bar = path.join(process.cwd(), "bar.js");
  say("bar.js", bar, "->", fs.existsSync(bar) ? fs.realpathSync(bar) : "missing");
  const real = fs.realpathSync;
  fs.realpathSync = Object.assign((file, ...args) => {
    const result = real(file, ...args);
    if (/node_modules/.test(result)) return result;
    const kept = module.exports.testEnvironmentOptions?.keepLinks;
    if (/(bar|linked.index)\.js$|_main$/.test(result)) say("realpathSync", file, "->", result, kept ? "kept" : "");
    return kept ? file : result;
  }, real);
  process.on("exit", () => {
    const report = COVERAGE_OUTPUT_FILE || "unset";
    say("report", path.resolve(report), fs.existsSync(report) ? fs.statSync(report).size + " bytes" : "missing");
    if (fs.existsSync(report)) say(fs.readFileSync(report, "utf8").split("\n").join("\nTRACE "));
  });
}
EOF
}

# Only prints: it must not stop the checks of the change.
windows_probe() {
  local name=$1 status=0
  echo "--- probe: $name"
  b coverage "${flags[@]}" --test_output=all //:cov_jest_lib >"$log" 2>&1 || status=$?
  tr -d '\r' <"$log" | grep -E 'TRACE|\|.*\|.*\||rror:|PASSED|FAILED' | head -n 80 || true
  if executed cov_jest_lib foobar >"$log" 2>&1; then
    echo "RESULT probe, $name: exit $status, reported"
  else
    echo "RESULT probe, $name: exit $status, not reported, $(wc -c <report.txt) bytes"
  fi
}

if [[ $RUNNER_OS == Windows ]]; then
  use coverage-alias-imports.test
  workspace
  trace
  windows_probe 'base, babel'
  printf '\nmodule.exports.testEnvironmentOptions = { keepLinks: true };\n' | configure
  windows_probe 'base, babel without realpath'
  use coverage-alias-imports.test
  workspace
  trace
  provider v8
  windows_probe 'base, v8'
fi

# Runs both parts, so that a failure of one still shows the other.
base_checks() {
  use coverage-alias-imports.test
  workspace
  provider v8
  must_pass b coverage "${flags[@]}" //:cov_jest_lib
  must_pass executed cov_jest_lib foobar
  must_fail 'same module' b coverage "${flags[@]}" //:cov_jest_alias
  must_pass b coverage "${flags[@]}" //:cov_jest_linked
  must_fail 'linked\(\) not reported' executed cov_jest_linked linked
  echo 'RESULT base: relative import reported, alias and package name not'
}

change_checks() {
  use coverage-alias-imports
  workspace
  provider v8
  must_pass b coverage "${flags[@]}" //:cov_jest_alias //:cov_jest_linked
  must_pass executed cov_jest_alias foobar
  must_pass executed cov_jest_linked linked
  echo 'RESULT with the change: alias and package name reported'
}

failed=0
(base_checks) || failed=1
(change_checks) || failed=1
if [[ $failed == 1 ]]; then echo 'RESULT: failed'; exit 1; fi
use coverage-alias-imports
cd e2e/coverage

if [[ $RUNNER_OS != Windows ]]; then
  must_pass ./test.sh
  cd ../smoke_jest_29
  must_pass ./test.sh
  cd "$root"
  must_pass b test --test_output=errors //...
fi
