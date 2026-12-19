"""Makes <root>/sdk.tar.xz from Apple's package, with its symlinks, and makes the trees in it use it: sdk_tar.py <root> [tree]..."""
import hashlib, lzma, os, re, struct, subprocess, sys, tarfile, urllib.request, zlib, io
import xml.etree.ElementTree as ET
root, trees = sys.argv[1], sys.argv[2:] or ["tar"]
module = open(f"{root}/{trees[0]}/MODULE.bazel", encoding="utf-8").read()
a = module.index("osx.from_archive("); b = module.index("\n)\n", a) + 3
tag = module[a:b]
pkg = urllib.request.urlopen(re.search(r'"(https://swcdn[^"]+)"', tag)[1]).read()
assert hashlib.sha256(pkg).hexdigest() == re.search(r'sha256 = "(\w+)"', tag)[1]
# xar: a header, a compressed table of contents, the files.
size, _, toc = struct.unpack(">HHQ", pkg[4:16])
for f in ET.fromstring(zlib.decompress(pkg[size:size + toc])).iter("file"):
    if f.find("name").text == "Payload":
        at = size + toc + int(f.find("data/offset").text); n = int(f.find("data/length").text)
        data = pkg[at:at + n]
i, cpio = 12, []
while i < len(data):
    n = struct.unpack(">Q", data[i + 8:i + 16])[0]
    cpio.append(lzma.decompress(data[i + 16:i + 16 + n])); i += 16 + n
cpio = b"".join(cpio)
prefix = "./Library/Developer/CommandLineTools/SDKs/"
links = 0
with tarfile.open(f"{root}/sdk.tar.xz", "w:xz", preset=0) as out:
    i = 0
    while True:
        h = cpio[i:i + 76]; assert h[:6] == b"070707"
        mode, name_size, file_size = int(h[18:24], 8), int(h[59:65], 8), int(h[65:76], 8)
        name = cpio[i + 76:i + 76 + name_size - 1].decode(); i += 76 + name_size
        body = cpio[i:i + file_size]; i += file_size
        if name == "TRAILER!!!": break
        if not name.startswith(prefix + "MacOSX26.5.sdk/"): continue
        t = tarfile.TarInfo(name[len(prefix):]); t.mode = mode & 0o777
        if mode & 0o170000 == 0o040000: t.type = tarfile.DIRTYPE
        elif mode & 0o170000 == 0o120000: t.type = tarfile.SYMTYPE; t.linkname = body.decode(); links += 1
        else: t.size = file_size
        out.addfile(t, io.BytesIO(body) if t.size else None)
    if sys.argv[2:]:
        # Without the fix, the fetch fails when nothing matches one of the rule's patterns, so to compare
        # the two, give each pattern a match.
        for f in "AppKit CoreFoundation Foundation IOKit Kernel Metal OSLog Python Ruby Security SystemConfiguration Tk".split():
            for d in ["System/Library/PrivateFrameworks", "System/Cryptexes/OS/System/Library/Frameworks"]:
                out.addfile(tarfile.TarInfo(f"MacOSX26.5.sdk/{d}/{f}.framework/x"))
        # This SDK has no Python.framework.
        out.addfile(tarfile.TarInfo("MacOSX26.5.sdk/System/Library/Frameworks/Python.framework/x"))
print("symlinks in sdk.tar.xz:", links)
sha = hashlib.sha256(open(f"{root}/sdk.tar.xz", "rb").read()).hexdigest()
tag = f'''osx.from_archive(
    sha256 = "{sha}",
    strip_prefix = "MacOSX26.5.sdk",
    type = "tar.xz",
    urls = ["file:///{root.lstrip('/')}/sdk.tar.xz"],
)
'''
for tree in trees:
    module = open(f"{root}/{tree}/MODULE.bazel", encoding="utf-8").read()
    a = module.index("osx.from_archive("); b = module.index("\n)\n", a) + 3
    open(f"{root}/{tree}/MODULE.bazel", "w", encoding="utf-8", newline="\n").write(module[:a] + tag + module[b:])
