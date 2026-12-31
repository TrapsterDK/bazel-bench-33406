source "$(dirname "$0")/b12-common.sh" js

use pipefail-grep
must_pass b coverage --nocache_test_results --test_output=errors //js/private/test/coverage:transpiled
must_pass b test --nocache_test_results --test_output=errors //npm/private/test/npm_package_publish:pack_test
for test in npm_translate_lock_package_visibility npm_translate_lock_replace_packages; do
  use pipefail-grep
  cd "e2e/$test"
  must_pass ./test.sh
done
