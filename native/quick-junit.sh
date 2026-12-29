#!/bin/bash
# The CI's test command, with Rust 1.85 and stable.
set -euo pipefail
for t in 1.85 stable; do
  rustup toolchain install "$t" --profile minimal >/dev/null 2>&1; rustc "+$t" --version
  cargo "+$t" test --workspace --all-features
  echo "RESULT Rust $t: tests pass"
done
