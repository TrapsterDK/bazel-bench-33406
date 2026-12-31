import ctypes
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
from ctypes import wintypes

k = ctypes.WinDLL("kernel32", use_last_error=True)
k.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                          wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
k.CreateFileW.restype = wintypes.HANDLE
k.SetFileInformationByHandle.argtypes = [wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD]
k.CloseHandle.argtypes = [wintypes.HANDLE]
k.DeleteFileW.argtypes = [wintypes.LPCWSTR]
k.SetFileAttributesW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD]
k.GetFileAttributesW.argtypes = [wintypes.LPCWSTR]
k.GetFileAttributesW.restype = wintypes.DWORD

INVALID = wintypes.HANDLE(-1).value
READONLY, NORMAL = 1, 0x80
DELETE, POSIX, IMAGE_CHECK, IGNORE_READONLY = 1, 2, 4, 0x10


def code(ok):
    return 0 if ok else ctypes.get_last_error()


def delete_file(path):
    return f"DeleteFileW={code(k.DeleteFileW(path))}"


def clear_and_delete_file(path):
    cleared = code(k.SetFileAttributesW(path, NORMAL))
    return f"SetFileAttributesW={cleared} {delete_file(path)}"


def disposition(info_class, value, size):
    def run(path):
        handle = k.CreateFileW(path, 0x10000, 7, None, 3, 0x00200000, None)
        if handle == INVALID:
            return f"CreateFileW={ctypes.get_last_error()}"
        data = wintypes.DWORD(value)
        result = code(k.SetFileInformationByHandle(handle, info_class, ctypes.byref(data), size))
        k.CloseHandle(handle)
        return f"CreateFileW=0 SetFileInformationByHandle={result}"
    return run


WAYS = {
    "DeleteFileW": delete_file,
    "clear read-only + DeleteFileW": clear_and_delete_file,
    "FileDispositionInfo": disposition(4, 1, 1),
    "Ex DELETE": disposition(21, DELETE, 4),
    "Ex DELETE|POSIX": disposition(21, DELETE | POSIX, 4),
    "Ex DELETE|POSIX|IGNORE_READONLY": disposition(21, DELETE | POSIX | IGNORE_READONLY, 4),
    "Ex DELETE|POSIX|IGNORE_READONLY|IMAGE_CHECK":
        disposition(21, DELETE | POSIX | IGNORE_READONLY | IMAGE_CHECK, 4),
}


def attributes(path):
    value = k.GetFileAttributesW(path)
    return "gone" if value == 0xFFFFFFFF else "read-only" if value & READONLY else "writable"


def main():
    program = pathlib.Path(sys.argv[1])
    env = {**os.environ, "PATH": f"{program.parent};{os.environ['PATH']}"}
    root = pathlib.Path(tempfile.mkdtemp(dir=sys.argv[2]))
    print("RESULT", sys.getwindowsversion())
    count = 0
    for state in ("running", "exited"):
        for target in ("other link", "own link"):
            for read_only in (False, True):
                for name, way in WAYS.items():
                    folder = root / str(count)
                    folder.mkdir()
                    count += 1
                    own, other = str(folder / "own.exe"), str(folder / "other.exe")
                    shutil.copyfile(program, own)
                    os.link(own, other)
                    if read_only and not k.SetFileAttributesW(own, READONLY):
                        raise ctypes.WinError(ctypes.get_last_error())
                    process = subprocess.Popen([own, "600"], env=env)
                    try:
                        process.wait(0.3)
                        sys.exit(f"the program ended early: {process.returncode}")
                    except subprocess.TimeoutExpired:
                        pass
                    if state == "exited":
                        process.kill()
                        process.wait()
                    path, kept = (other, own) if target == "other link" else (own, other)
                    result = way(path)
                    alive = process.poll() is None
                    print(f"RESULT {state} | {target} | {'read-only' if read_only else 'writable'} | {name} | "
                          f"{result} | deleted link: {attributes(path)}, kept link: {attributes(kept)}, "
                          f"program alive: {alive}", flush=True)
                    if alive != (state == "running"):
                        sys.exit("the program is not in the expected state")
                    if alive:
                        process.kill()
                        process.wait()
    print(f"RESULT {count} cases")


main()
