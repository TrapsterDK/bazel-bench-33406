"""Counts files with more than one link under <output_base>/sandbox (kept by --sandbox_debug)."""

import os
import sys

base = os.path.join(sys.argv[1], "sandbox")
total = linked = 0
example = None
for root, dirs, files in os.walk(base):
    for f in files:
        p = os.path.join(root, f)
        try:
            st = os.lstat(p)
        except OSError:
            continue
        total += 1
        if st.st_nlink > 1:
            linked += 1
            if example is None:
                example = "%s nlink=%d" % (p, st.st_nlink)
print("files under %s: %d, with more than one link: %d" % (base, total, linked))
print("example: %s" % example)
