"""Removes one fix from the Bazel checkout in the current directory, or lists all of them."""

import sys

CACHE = 'src/main/java/com/google/devtools/build/lib/bazel/repository/cache/LocalRepoContentsCache.java'
UNREPORTED = 'src/main/java/com/google/devtools/build/lib/bazel/repository/cache/UnreportedFreeSpace.java'
MODULE = 'src/main/java/com/google/devtools/build/lib/bazel/BazelRepositoryModule.java'
FETCH = 'src/main/java/com/google/devtools/build/lib/bazel/repository/RepositoryFetchFunction.java'
DOWNLOAD = 'src/main/java/com/google/devtools/build/lib/bazel/repository/downloader/DownloadManager.java'
DISPATCHER = 'src/main/java/com/google/devtools/build/lib/runtime/BlazeCommandDispatcher.java'

IDLE_TASK = """        if (minFreeSpace > 0) {
          env.addIdleTask(
              repositoryCache.getRepoContentsCache().createFreeSpaceIdleTask(minFreeSpace));
        }
"""
LOCKED = """              "interrupted while waiting for the lock on the repo contents cache", e);
        }
"""
FREE_SPACE = """  private boolean freeSpace(long minFreeSpace) throws InterruptedException, IOException {
    root.createDirectoryAndParents();
"""
KEPT_BY_CHECK = """        if (leasedAtStart.contains(entry.candidate().id()) || isLinked(entry.candidate())) {
"""
LEASED = """    if (leased.contains(candidate.id())) {
      return Deletion.IN_USE;
    }
"""
FREE_ORPHANS = """      deleteAllOrphans(leases, trashDir);
      deleteTrash(trashDir);
"""
RETURNS_UNMOVABLE = """      logMoveFailure(candidate.contentsDir(), e);
      return Deletion.UNMOVABLE;
"""
CONTENTS_NOT_MOVED = """    } catch (IOException e) {
      logMoveFailure(candidate.contentsDir(), e);
      try {
"""
STAGE_INPUTS = '      candidate.recordedInputsFile().renameTo(stagedInputs);\n'
KEEP_INPUTS = '      try {\n        stagedInputs.renameTo(candidate.recordedInputsFile());\n'
# Without the call: it also deletes every value that isn't up to date, whatever it is asked for.
DELETE_VALUES = """    evaluator.delete(
        k ->
            k.functionName().equals(SkyFunctions.REPOSITORY_DIRECTORY)
                && toForget.contains(k.argument()));
"""

# Name: (file, [(old text, new text)]).
MUTATIONS = {
    'size-limit-deletes-linked': (
        CACHE, [('      if (isLinked(entry.candidate())) {\n        inUse', '      if (maxSize < 0) {\n        inUse')]),
    'free-space-deletes-linked': (
        CACHE, [(KEPT_BY_CHECK, KEPT_BY_CHECK.replace(' || isLinked(entry.candidate())', ''))]),
    'free-space-measures-leased': (
        CACHE, [(KEPT_BY_CHECK, KEPT_BY_CHECK.replace('leasedAtStart.contains(entry.candidate().id()) || ', ''))]),
    'free-space-deletes-leased': (
        CACHE, [(KEPT_BY_CHECK, KEPT_BY_CHECK.replace('leasedAtStart.contains(entry.candidate().id()) || ', '')),
                (LEASED, '')]),
    'free-space-does-nothing': (
        CACHE, [(FREE_SPACE, FREE_SPACE + '    if (minFreeSpace > 0) {\n      return true;\n    }\n')]),
    'free-space-ignores-what-is-free': (
        CACHE, [('    if (unreportedFreeSpace.missing(minFreeSpace, usableSpace.of(root)) == 0) {\n', '    if (minFreeSpace < 0) {\n'),
                ('      if (missing == 0) {\n        return true;\n      }\n      logger', '      logger')]),
    'free-space-keeps-trash': (
        CACHE, [('      deleteAllOrphans(leases, trashDir);\n      deleteTrash(trashDir);\n', '      deleteAllOrphans(leases, trashDir);\n')]),
    'free-space-deletes-trash-last': (
        CACHE, [('        // A new command interrupts this, so free the space of each entry before the next one.\n        deleteTrash(trashDir);\n', '')]),
    'free-space-follows-trash-symlink': (
        CACHE, [('      if (!isOwnDirectory(trashDir)) {\n        return true;\n      }\n', '')]),
    'recorded-inputs-deleted-first': (
        CACHE, [(STAGE_INPUTS, '      candidate.recordedInputsFile().delete();\n'),
                (KEEP_INPUTS, '      try {\n        stagedInputs.delete();\n')]),
    'contents-moved-first': (
        CACHE, [(STAGE_INPUTS, '      candidate.recordedInputsFile().isWritable();\n'),
                ('      stagedInputs.delete();\n', '      candidate.recordedInputsFile().delete();\n'),
                (KEEP_INPUTS, '      try {\n        stagedInputs.delete();\n')]),
    'recorded-inputs-that-stay-stop-all': (
        CACHE, [(RETURNS_UNMOVABLE,
                 '      throw new java.io.UncheckedIOException(e);\n')]),
    'recorded-inputs-not-kept-stop-all': (
        CACHE, [('        logger.atInfo().withCause(e2).log("Could not keep %s", candidate.contentsDir());\n',
                 '        throw new java.io.UncheckedIOException(e2);\n')]),
    'unreadable-directory-stops-all': (
        CACHE, [('      logListFailure(entryDir, e);\n      return ImmutableList.of();\n',
                 '      throw new java.io.UncheckedIOException(e);\n')]),
    'free-space-keeps-leftovers': (
        CACHE, [('      deleteAllOrphans(leases, trashDir);\n      deleteTrash(trashDir);\n', '      deleteTrash(trashDir);\n')]),
    'size-limit-keeps-leftovers': (
        CACHE, [('    deleteAllOrphans(leases, trashDir);\n    boolean limited', '    boolean limited')]),
    'unmoved-counts-as-freed': (CACHE, [('deletion == Deletion.MOVED ? size : 0', 'deletion == Deletion.IN_USE ? 0 : size')]),
    'unmovable-evicts-newer': (
        CACHE, [('case UNMOVABLE -> undeletable += entry.size();', 'case UNMOVABLE -> inUse += entry.size();')]),
    'unmovable-evicts-older': (
        CACHE, [('case UNMOVABLE -> undeletable += entry.size();',
                 'case UNMOVABLE -> { undeletable += entry.size(); deleteOlder = true; }')]),
    'newest-deleted-first': (
        CACHE, [('deleteOlder ? candidates.size() - 1 : firstToDelete', 'firstToDelete')]),
    'oldest-deleted-first': (
        CACHE, [('deleteOlder ? candidates.size() - 1 : firstToDelete', 'candidates.size() - 1')]),
    'keeps-older': (CACHE, [('case MOVED -> deleteOlder = true;', 'case MOVED -> {}')]),
    'unmoved-contents-stay-writable': (
        CACHE, [('        contentsDir.setWritable(false);\n', '        contentsDir.isWritable();\n')]),
    'unmovable-counts-as-limited': (
        CACHE, [('return kept + undeletable <= maxSize;', 'return kept <= maxSize;')]),
    'in-use-evicts-nothing': (
        CACHE, [('case IN_USE -> inUse += entry.size();', 'case IN_USE -> {}')]),
    'in-use-evicts-older': (
        CACHE, [('case IN_USE -> inUse += entry.size();',
                 'case IN_USE -> { inUse += entry.size(); deleteOlder = true; }')]),
    'leftovers-cause-a-pass': (
        CACHE, [('    if (limited) {\n', '    if (limited && trashDir.getDirectoryEntries().isEmpty()) {\n')]),
    'trash-stops-gc': (
        CACHE, [('        logger.atInfo().withCause(e).log("Could not delete %s", trashEntry);\n',
                 '        throw new java.io.UncheckedIOException(e);\n')]),
    'gone-evicts-older': (
        CACHE, [('moved ? Deletion.MOVED : Deletion.GONE', 'moved ? Deletion.MOVED : Deletion.valueOf("MOVED")')]),
    'unreadable-lease-not-retried': (
        CACHE, [('since a lease can\'t be read");\n        return false;\n      }\n    }\n    if (kept',
                 'since a lease can\'t be read");\n        return true;\n      }\n    }\n    if (kept')]),
    'old-layout-in-use-evicts-newer': (
        CACHE, [('          entries.removeIf(SizedEntry::oldLayout);\n', '')]),
    'unopened-lease-is-ending': (
        CACHE, [('e instanceof FileNotFoundException && isGone(entriesFile)', 'e instanceof FileNotFoundException && (isGone(entriesFile) || id != null)')]),
    'ending-lease-stops-gc': (
        CACHE, [('e instanceof FileNotFoundException && isGone(entriesFile)', 'isGone(entriesFile) && id == null')]),
    'unlistable-leases-are-none': (
        CACHE, [('        if (!isGone(leasesDir)) {\n          throw e;\n        }\n', '')]),
    'inaccessible-contents-are-gone': (
        CACHE, [('if (!isGone(candidate.contentsDir())) {', 'if (candidate.contentsDir().exists(Symlinks.NOFOLLOW)) {')]),
    'unreadable-lease-keeps-trash': (
        CACHE, [(FREE_ORPHANS, '      Set<String> unused = leases.read();\n' + FREE_ORPHANS)]),
    'unlistable-directory-stops-gc': (
        CACHE, [('      logListFailure(entryDir, e);\n      return;\n', '      throw new java.io.UncheckedIOException(e);\n')]),
    'unreadable-inputs-stop-gc': (
        CACHE, [('        logger.atInfo().log("Could not read %s: %s", recordedInputsFile, e);\n        continue;\n',
                 '        throw new java.io.UncheckedIOException(e);\n')]),
    'missing-trash-deletes-entry': (
        CACHE, [('if (!isGone(candidate.contentsDir())) {', 'if (trashDir != null) {'),
                (CONTENTS_NOT_MOVED, '    } catch (FileNotFoundException e) {\n      moved = false;\n' + CONTENTS_NOT_MOVED)]),
    'unknown-space-is-a-full-disk': (
        CACHE, [('    if (usable == 0 && file.getTotalSpace() == 0) {\n', '    if (usable < 0) {\n')]),
    'freed-by-others-ignored': (CACHE, [('    return usable >= minFreeSpace ? 0 : Math', '    return Math')]),
    'no-check-when-added': (
        CACHE, [('    recordLink(repoName, newEntry);\n    freeSpaceDuringCommand();\n', '    recordLink(repoName, newEntry);\n')]),
    'never-gives-up': (CACHE, [('      if (!nothingLeftToDelete) {\n', '      if (minFreeSpace > 0) {\n')]),
    'keeps-used-within-two-hours': (
        CACHE, [(KEPT_BY_CHECK, KEPT_BY_CHECK.replace(
            ')) {\n', ')\n            || entry.mtimeNanos() > (System.currentTimeMillis() - 7_200_000L) * 1_000_000L) {\n'))]),
    'two-servers-at-once': (
        CACHE, [('        FileSystemLock.tryGet(root.getChild(FREE_SPACE_LOCK_PATH), LockMode.EXCLUSIVE)) {\n',
                 '        FileSystemLock.get(root.getChild("other"), LockMode.SHARED)) {\n')]),
    'late-space-not-counted': (UNREPORTED, [('    return missing - bytes;\n', '    return missing;\n')]),
    'late-space-counted-if-it-grew': (UNREPORTED, [('usable > usableAtStart ? 0 : ', '')]),
    'late-space-not-capped': (UNREPORTED, [('Math.min(unreported, deleted)', 'unreported')]),
    'late-space-capped-by-usable': (
        UNREPORTED, [('Math.min(unreported, deleted)', 'Math.min(unreported, Math.min(deleted, usable))')]),
    'idle-task-added-after-lock': (MODULE, [(IDLE_TASK, ''), (LOCKED, LOCKED + IDLE_TASK)]),
    'no-idle-task': (MODULE, [(IDLE_TASK, '')]),
    'links-not-released': (
        MODULE, [('        forgetLinksOfUndefinedRepos(skyframeExecutor.getEvaluator());\n',
                  '        if (skyframeExecutor.getEvaluator() == null) {\n'
                  '          forgetLinksOfUndefinedRepos(skyframeExecutor.getEvaluator());\n        }\n')]),
    'values-kept': (
        MODULE, [(DELETE_VALUES, '')]),
    'no-check-before-fetch': (FETCH, [('      repoContentsCache.freeSpaceDuringCommand();\n', '')]),
    'no-check-before-download': (
        DOWNLOAD, [('    freeSpaceCheck.run();\n    for (int attempt', '    for (int attempt')]),
    'no-check-after-download': (DOWNLOAD, [('            freeSpaceCheck.run();\n', '')]),
    'no-checks-during-command': (
        CACHE, [('    if (minFreeSpace <= 0 || root == null) {\n', '    if (minFreeSpace != 0 || root == null) {\n')]),
    'invalid-options-keep-idle-tasks': (
        DISPATCHER, [('    return parseResults.detailedExitCode().isSuccess()\n', '    return parseResults != null\n')]),
}


def exit_site(text, index):
  """Drops the idle tasks at one of the places where a command fails early."""
  marker = 'result = earlyExitResult('
  parts = text.split(marker)
  assert len(parts) == 7, len(parts)
  exit_code = parts[index].split(', parseResults')[0]
  parts[index] = exit_code + ')' + parts[index].split('env)', 1)[1]
  before = marker.join(parts[:index])
  return before + 'result = BlazeCommandResult.detailedExitCode(' + marker.join(parts[index:])


def main():
  name = sys.argv[1]
  if name.startswith('early-exit-'):
    path = DISPATCHER
    with open(path) as f:
      text = exit_site(f.read(), int(name.removeprefix('early-exit-')))
  else:
    path, edits = MUTATIONS[name]
    with open(path) as f:
      text = f.read()
    for old, new in edits:
      assert text.count(old) == 1, (name, text.count(old), old)
      text = text.replace(old, new)
  with open(path, 'w') as f:
    f.write(text)


if __name__ == '__main__':
  main()
