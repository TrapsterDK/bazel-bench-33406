"""Usage: python leftovers.py BASE FIX OUTPUT_BASE"""

import os
import pathlib
import shutil
import stat
import sys

import run

BUILDS = 5


def describe(output_base):
    for path in (output_base / "sandbox" / "_moved_trash_dir").rglob("*.exe"):
        info = os.stat(path)
        read_only = bool(info.st_file_attributes & stat.FILE_ATTRIBUTE_READONLY)
        print(f"RESULT left: {path.name}, {info.st_nlink} links, read-only: {read_only}", flush=True)


def main():
    output_base = pathlib.Path(sys.argv[3]).resolve()
    workspace = output_base.with_name(output_base.name + "-workspace")
    shutil.copytree(run.HERE / "workspace", workspace)
    run.write_sources(workspace, directories=0)
    sides = [run.Bazel(name, binary, workspace, output_base)
             for name, binary in zip(("base", "fix"), sys.argv[1:3])]
    sides[0]("build", "--nobuild", "//:crates", tries=5)
    sides[0]("shutdown")
    totals = {"base": 0, "fix": 0}
    for build in range(BUILDS):
        for side in sides if build % 2 else sides[::-1]:
            run.empty_trash(sides[1], output_base)
            side("clean")
            log = side("build", "//:crates").stderr
            actions = run.sandboxed(log)
            if not actions:
                raise run.Invalid("no action ran in the sandbox of hard links")
            _, left = run.wait_for_deletion(side, output_base, side.server_log(), f"build {build}")
            print(f"RESULT build {build}, {side.name}: {actions} sandboxed actions, {left} sandboxes left", flush=True)
            describe(output_base)
            side("shutdown")
            totals[side.name] += left
    print(f"RESULT left in {BUILDS} builds: {totals}")
    if not totals["base"] or totals["fix"]:
        sys.exit("RESULT NOT as expected")
    print("RESULT as expected")


try:
    main()
except run.Invalid as error:
    sys.exit(f"RESULT invalid measurement: {error}")
