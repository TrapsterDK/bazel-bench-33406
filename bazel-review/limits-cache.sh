# Tests of the repo contents cache itself.
source "$(dirname "${BASH_SOURCE[0]}")/limits-common.sh"
t=//src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests
check all-fixes 0 $t
for name in size-limit-deletes-linked free-space-deletes-linked free-space-measures-leased \
  free-space-deletes-leased free-space-does-nothing free-space-ignores-what-is-free \
  free-space-keeps-trash free-space-deletes-trash-last free-space-follows-trash-symlink \
  recorded-inputs-deleted-first contents-moved-first unmoved-counts-as-freed \
  recorded-inputs-that-stay-stop-all recorded-inputs-not-kept-stop-all \
  unreadable-directory-stops-all unmovable-evicts-newer unmovable-evicts-older \
  unmovable-counts-as-limited newest-deleted-first oldest-deleted-first \
  keeps-older in-use-evicts-nothing in-use-evicts-older \
  unmoved-contents-stay-writable leftovers-cause-a-pass trash-stops-gc \
  gone-evicts-older unreadable-lease-not-retried \
  old-layout-in-use-evicts-newer unopened-lease-is-ending ending-lease-stops-gc \
  unlistable-leases-are-none inaccessible-contents-are-gone \
  unreadable-lease-keeps-trash unlistable-directory-stops-gc unreadable-inputs-stop-gc \
  missing-trash-deletes-entry free-space-keeps-leftovers size-limit-keeps-leftovers \
  unknown-space-is-a-full-disk freed-by-others-ignored no-check-when-added never-gives-up \
  keeps-used-within-two-hours two-servers-at-once late-space-not-counted \
  late-space-counted-if-it-grew late-space-not-capped late-space-capped-by-usable \
  no-checks-during-command; do
  without $name $t
done
finish
