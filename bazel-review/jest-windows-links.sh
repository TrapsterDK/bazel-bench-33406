# Which links of the npm package store does Bazel 8.9.0 create on Windows, and does a test find its
# packages through them? The base is not patched; only the version of bazel_features changes.
source "$(dirname "$0")/b12-common.sh" jest
export USE_BAZEL_VERSION=8.9.0

target=cov_jest_lib
flags=(--nocache_test_results --test_output=errors --enable_runfiles --build_runfile_links --lockfile_mode=update)
wrong=0

expect() {
  if [[ $2 == "$3" ]]; then echo "RESULT $1: $2 (expected)"; else echo "RESULT $1: $2 (WRONG, expected $3)"; wrong=1; fi
}

links() {
  local store='D:\b\execroot\_main\bazel-out\x64_windows-fastbuild\bin\node_modules\.aspect_rules_js'
  powershell -NoProfile -Command "Get-ChildItem -Force '$store\\*\\node_modules\\*','$store\\*\\node_modules\\@*\\*' | Where-Object LinkType | Group-Object { \$_.LinkType + ' directory=' + \$_.PSIsContainer } | ForEach-Object { 'RESULT $1 links: ' + \$_.Count + ' ' + \$_.Name }" || true
  echo "--- the link that import-local needs, then its target"
  cmd /c dir /a "$store\\import-local@3.2.0\\node_modules" || true
  fsutil reparsepoint query "$store\\import-local@3.2.0\\node_modules\\resolve-cwd" | head -n 8 || true
  cmd /c dir /a "$store\\resolve-cwd@3.0.0\\node_modules" || true
}

# Cleans first: a link that is made again after its target exists always gets the right type.
try() {
  local name=$1 command=$2 expected=$3 status=0 found
  b clean >/dev/null 2>&1
  b "$command" "${flags[@]}" "//:$target" >"$log" 2>&1 || status=$?
  if ! grep -q 'Executed 1 out of 1 test' "$log"; then
    tail -n 80 "$log"
    found='no test ran'
  elif grep -q 'Cannot find module' "$log"; then
    grep -m 2 -A 3 'Cannot find module' "$log"
    found='module not found'
  else
    found='modules found'
  fi
  echo "RESULT $name, $command: exit $status"
  if [[ $status != 0 && $found == 'modules found' ]]; then tail -n 80 "$log"; fi
  expect "$name, $command" "$found" "$expected"
  links "$name, $command"
}

use
cd e2e/coverage
try 'bazel_features 1.41.0' test 'module not found'
try 'bazel_features 1.41.0' coverage 'module not found'

echo '=== without --windows_enable_symlinks'
with_symlinks=("${startup[@]}")
startup=(--output_base=D:/b)
try 'bazel_features 1.41.0 without --windows_enable_symlinks' test 'modules found'
startup=("${with_symlinks[@]}")

echo '=== bazel_features 1.43.0'
printf '\nbazel_dep(name = "bazel_features", version = "1.43.0")\n' >>MODULE.bazel
try 'bazel_features 1.43.0' test 'modules found'
try 'bazel_features 1.43.0' coverage 'modules found'

if ((wrong)); then echo 'RESULT: not as predicted'; exit 1; fi
echo 'RESULT: as predicted'
