"""Adds a time stamp after each step of a rule, for measuring the steps."""
import re, sys
path, variant = sys.argv[1:]
MARK = '''
def _mark(rctx, name):
    perl = [p for p in ["C:/Program Files/Git/usr/bin/perl.exe", "/usr/bin/perl"] if rctx.path(p).exists][0]
    print("MARK " + name + " " + rctx.execute([perl, "-MTime::HiRes=time", "-e", "printf '%d', time*1000"]).stdout)

'''
STEPS = {
    "old": [
        ("http_pkg_archive.bzl", "    strip_prefix = \"\"\n", "start", 0),
        ("http_pkg_archive.bzl", "    for file, label in", "pkgutil", 0),
    ],
    "pr1081": [
        ("http_pkg_archive.bzl", "    platform = repo_utils", "start", 0),
        ("http_pkg_archive.bzl", "    rctx.file(\".downloaded.payload\"", "pkgutil", 0),
        ("http_pkg_archive.bzl", "    # Paths in the payload start", "unwrap payload", 0),
        ("http_pkg_archive.bzl", "    # Windows only creates", "bsdtar filter", 0),
        ("http_pkg_archive.bzl", "    files, symlinks = parse_mtree", "bsdtar mtree", 0),
        ("http_pkg_archive.bzl", "    symlinks_file =", "parse mtree", 0),
        ("http_pkg_archive.bzl", "    for path, source in _files_behind", "bsdtar extract", 0),
        ("http_pkg_archive.bzl", "        rctx.file(\n            rctx.attr.dst", "COPIES", 1),
        ("http_pkg_archive.bzl", "    for file, label in", "copies", 0),
    ],
    "new": [
        ("http_pkg_archive.bzl", "    host_pkgutil =", "start", 0),
        ("http_pkg_archive.bzl", "    rctx.file(\".downloaded.payload\"", "pkgutil", 0),
        ("http_pkg_archive.bzl", "    # Paths in the payload start", "unwrap payload", 0),
        ("extract_without_symlinks.bzl", "    run(\"-cf\", \".downloaded.mtree\"", "bsdtar filter", 0),
        ("extract_without_symlinks.bzl", "    files, symlinks = parse_mtree", "bsdtar mtree", 0),
        ("extract_without_symlinks.bzl", "    excludes = dst", "parse mtree", 0),
        ("extract_without_symlinks.bzl", "    # -k keeps", "bsdtar extract", 0),
        ("extract_without_symlinks.bzl", "    run(\"-xkf\"", "find files behind symlinks, write links archive", 0),
        ("http_pkg_archive.bzl", "    for file, label in", "bsdtar links", 0),
    ],
}
by_file = {}
for file, anchor, name, special in STEPS[variant]:
    text = by_file.get(file) or open(path + "/" + file, encoding="latin1").read()
    assert text.count(anchor) == 1, (file, anchor, text.count(anchor))
    if special:  # Time _files_behind_symlinks apart from the copies.
        text = text.replace("    for path, source in _files_behind_symlinks(files, symlinks).items():",
                            "    behind = _files_behind_symlinks(files, symlinks)\n    _mark(rctx, \"files behind symlinks\")\n    for path, source in behind.items():")
    else:
        text = text.replace(anchor, '    _mark(rctx, "%s")\n%s' % (name, anchor))
    by_file[file] = text
for file, text in by_file.items():
    cut = text.index("\ndef ")
    open(path + "/" + file, "w", encoding="latin1", newline="\n").write(text[:cut] + MARK + text[cut:])
