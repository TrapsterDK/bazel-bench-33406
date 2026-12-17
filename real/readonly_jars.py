"""Prints '<read-only>\t<writable>' counts of the .jar outputs under <execroot>/bazel-out.

Bazel makes outputs read-only (FILE_ATTRIBUTE_READONLY on Windows) once an action finishes.
"""

import os
import stat
import sys

out = os.path.join(sys.argv[1], "bazel-out")
ro = rw = 0
for root, dirs, files in os.walk(out):
    for f in files:
        if not f.endswith(".jar"):
            continue
        attrs = os.lstat(os.path.join(root, f)).st_file_attributes
        if attrs & stat.FILE_ATTRIBUTE_READONLY:
            ro += 1
        else:
            rw += 1
print("%d\t%d" % (ro, rw))
