source "$(dirname "$0")/ruby/common.sh"

# Maven Central sometimes answers 429 Too Many Requests.
download() {
  for wait in 60 180 300 0; do
    b build --nobuild "$@" && return
    sleep "$wait"
  done
  return 1
}

use windows-install-isolation
must_pass b run :buildifier.check
must_pass download ...
must_pass b test --test_output=errors ...
must_pass download --ignore_dev_dependency //ruby/tests:all
must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
