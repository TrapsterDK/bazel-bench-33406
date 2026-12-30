# Edited inputs that worker sandboxes share as hard links, before and after the fix.
source "$(dirname "${BASH_SOURCE[0]}")/stale-common.sh"
before=(
  editReachesNoOtherWorker=fail
  editFailsTheRequest=fail
  editReachesNoLaterRequest=fail
  editRightAfterNewLink=pass
  linksOfTheStoreCauseNoReads=pass
  workerKeepsInputThatItHasOpenExclusively=pass
  # Fails if Windows can create a hard link to a file that is open exclusively.
  newWorkerCanReadInputThatAnotherOneHasOpenExclusively=any
  exclusivelyOpenInputWithKnownChangeTime=pass
)
after=(
  editReachesNoOtherWorker=pass
  editFailsTheRequest=pass
  editReachesNoLaterRequest=pass
  editRightAfterNewLink=pass
  linksOfTheStoreCauseNoReads=pass
  workerKeepsInputThatItHasOpenExclusively=pass
  newWorkerCanReadInputThatAnotherOneHasOpenExclusively=pass
  exclusivelyOpenInputWithKnownChangeTime=pass
)
stale NativeLinks links
