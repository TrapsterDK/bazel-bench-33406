# Benchmark for bazelbuild/bazel#33406

[bazelbuild/bazel#33406](https://github.com/bazelbuild/bazel/pull/33406) runs path mapped spawns on
Windows in a separate execroot whose inputs are hard links to the main execroot (copies when a link
fails). This repository measures what hard links cost and where they stop working, on GitHub hosted
Windows runners. Run the `bench` workflow by hand (`workflow_dispatch`).

## Microbench (`micro/`)

`LinkBench.java` runs on the JDK that Bazel embeds at the PR head (Zulu 27) and uses the same JDK
calls as Bazel: `Files.createLink` for a link (`JavaIoFileSystem.createFSDependentHardLink`),
`Files.copy(REPLACE_EXISTING, COPY_ATTRIBUTES)` for the fallback (`FileSystemUtils.copyFile`), and
`Files.createSymbolicLink` for comparison. Each case stages N distinct source files into an empty
directory and then deletes them one by one; the arm order rotates every round.

`Probe.java`, `volumes.ps1` and `ctime.ps1` check the limitations: other volumes, ReFS, Dev Drive,
exFAT, FAT32 and an SMB share (on VHDX files and `\\localhost`), the link count limit, attributes and
ACLs shared through links, open handles and sharing modes, and ChangeTime updates.

`env.ps1` records the OS build, volumes, elevation, symlink privilege and the Defender state, and
checks with the EICAR test string whether real-time protection scans the work directory. Defender
mode `default` leaves the runner image as it is; `strict` removes all Defender exclusions first.

## Path mapped Java build (`real/`)

The `build` job builds `bazel.exe` at the PR head with `force-copy.patch`, which adds a JVM property
(`-Dbench.hardlink_sandbox.force_copy=true`) that sends every file through the copy fallback. Both
arms use that one binary, workspace, disk and flag set; only the property differs.

The workspace (`gen_workspace.py`) has 80 `java_library` targets in 8 layers of 10 (8 classes
each, three deps each) and one `java_binary`. Each round builds it from `bazel clean` with
`--experimental_output_paths=strip --spawn_strategy=hardlink-sandbox,local`, so every path mapped
spawn (Javac, Turbine) runs in the hard link execroot, followed by a no-op build. Per-spawn setup
times come from the execution log, sandbox input creation and deletion times from the profile.

## DeletePath fix (`real/fix-readonly.patch`, `native/`)

Bazel's `DeletePath` cleared the read-only attribute before deleting a read-only file. The attribute
belongs to the file, so deleting a sandbox's hard link made the main execroot output writable.
`real/fix-readonly.patch` deletes read-only files with `FileDispositionInfoEx` and
`FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE` instead. The `bench` workflow builds Bazel with it
when `fix` is `true`. Each round of the real build now starts with `bazel clean --expunge` (fresh
server, empty output base) and runs a second no-op build after the first.

The `native` workflow runs `//src/test/native/windows:file_test` with only the new tests (they must
fail) and with the fix (they must pass), then runs both test binaries' delete tests with
`TEST_TMPDIR` on NTFS, ReFS, Dev Drive, exFAT and FAT32 volumes.
