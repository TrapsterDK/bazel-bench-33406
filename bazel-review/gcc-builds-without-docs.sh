# Builds the x86_64 toolchain with the change, checks what it leaves out, and uses it.
set -euo pipefail
git apply ../bench/bazel-review/gcc-builds-without-docs.patch
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup /opt/hostedtoolcache/CodeQL /usr/share/swift
docker system prune -af >/dev/null
df -h / | tail -1
mkdir -p "$RUNNER_TEMP/out" "$RUNNER_TEMP/tc"
./build.sh 14.3.0 x86_64 "$RUNNER_TEMP/out" > "$RUNNER_TEMP/build.log" 2>&1 || { tail -n 120 "$RUNNER_TEMP/build.log" | cut -c1-400; echo "RESULT the build fails"; exit 1; }
tail -n 3 "$RUNNER_TEMP/build.log"
archive=$RUNNER_TEMP/out/gcc-toolchain-14.3.0-x86_64.tar.xz
tar xf "$archive" -C "$RUNNER_TEMP/tc"
cd "$RUNNER_TEMP/tc"
echo "RESULT archive $(stat -c %s "$archive") bytes, extracted $(du -sm . | cut -f1) MiB"
left=$(find . -name '*gprofng*' -o -path '*/share/info' -o -path '*/share/locale' -o -path '*/share/man')
if [ -n "$left" ]; then echo "$left" | head -20; echo "RESULT some of the files are still there"; exit 1; fi
echo "RESULT no gprofng, manuals or translations"
gcc=$(ls "$PWD"/bin/*-gcc | head -1)
printf '#include <stdio.h>\nint main(void) { puts("hello from C"); }\n' > hello.c
printf '#include <iostream>\n#include <vector>\nint main() { std::vector<int> v{1, 2}; std::cout << "hello from C++ " << v.size() << "\\n"; }\n' > hello.cc
for linker in bfd gold lld; do
  "$gcc" -fuse-ld=$linker -O2 hello.c -o hello-c && ./hello-c
  "${gcc%gcc}g++" -fuse-ld=$linker -O2 -static-libstdc++ hello.cc -o hello-cc && ./hello-cc
  echo "RESULT C and C++ programs work with $linker"
done
