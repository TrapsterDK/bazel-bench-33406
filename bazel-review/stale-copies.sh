# Edited copies of inputs in a worker sandbox, before and after the fix.
source "$(dirname "${BASH_SOURCE[0]}")/stale-common.sh"
before=(
  editedWorkerFileIsReplaced=fail
  # Only fails if the edit is in the clock tick of the staging.
  inputEditedRightAfterStagingIsReplaced=any
  exclusivelyOpenWorkerFileIsKept=pass
)
after=(
  editedWorkerFileIsReplaced=pass
  inputEditedRightAfterStagingIsReplaced=pass
  exclusivelyOpenWorkerFileIsKept=pass
)
stale NativeCopies copies
