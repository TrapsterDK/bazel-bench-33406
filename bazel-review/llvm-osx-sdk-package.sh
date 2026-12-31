source "$(dirname "$0")/small-fixes/common.sh"

no_rules_python() {
  b query 'buildfiles(//tools:llvm-nm)' >"$out" || return
  if grep 'rules_python' "$out"; then echo "loads rules_python"; return 1; fi
}

use
must_fail 'loads rules_python' no_rules_python

use osx-sdk
must_pass no_rules_python
must_pass b run //tools/update_osx_sdk -- --help
