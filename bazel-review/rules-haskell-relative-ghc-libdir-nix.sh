# Runs the new tests with GHC from nixpkgs, as the Nixpkgs jobs of the repository do: once normally
# and once with profiling. Shows that the first version of the tests fails with profiling only.
set -eu
patch=$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir.patch)
old_tests=$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir-old-tests.patch)
git apply "$patch"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc
curl --proto '=https' -fsSL https://nixos.org/nix/install -o "$RUNNER_TEMP/install-nix"
sh "$RUNNER_TEMP/install-nix" --no-daemon > "$RUNNER_TEMP/install.log" 2>&1 || { tail -30 "$RUNNER_TEMP/install.log"; exit 1; }
. "$HOME/.nix-profile/etc/profile.d/nix.sh"
export NIX_PATH=nixpkgs=$PWD/nixpkgs/default.nix
cat > "$RUNNER_TEMP/tests.sh" <<'SH'
flags="--config=linux-nixpkgs --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors"
filter=-requires_dynamic,-skip_profiling
package=//tests/haskell_cabal_ghcversion_file
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }
run() {
  rc=0
  bazel ${command:-test} $flags "$@" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -60 "$RUNNER_TEMP/log" | cut -c1-600
}
run "$package/..."
result "new tests" "exit $rc" "exit 0"
run -c dbg --build_tag_filters=$filter --test_tag_filters=$filter "$package/..."
result "new tests with profiling" "exit $rc" "exit 0"
command=coverage run "$package/..."
result "new tests with coverage" "exit $rc" "exit 0"
git -C .. apply "$OLD_TESTS"
run "$package/..."
result "first version of the tests" "exit $rc" "exit 0"
run -c dbg --build_tag_filters=$filter --test_tag_filters=$filter "$package/..."
result "first version of the tests with profiling" "exit $rc" "exit 3"
bazel shutdown
exit $status
SH
export OLD_TESTS=$old_tests
cd rules_haskell_tests
nix-shell ../shell.nix --arg docTools false --argstr ghcVersion 9.6.7 --pure \
  --keep RUNNER_TEMP --keep OLD_TESTS --keep NIX_PATH --keep CI --run "bash $RUNNER_TEMP/tests.sh"
