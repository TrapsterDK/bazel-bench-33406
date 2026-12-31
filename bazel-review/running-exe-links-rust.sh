# Counts the sandboxes that a Rust build leaves behind without and with delete-fallback.patch.
set -eo pipefail
D=$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")/running-exe-links
export PYTHONUTF8=1
python=$(ls -d C:/hostedtoolcache/windows/Python/3.1[2-4].*/x64/python.exe | tail -1)
mkdir ../out
for side in base fix; do
  patch=hardlink-sandbox
  if [ "$side" = fix ]; then patch=delete-fallback; fi
  git apply "$D/$patch.patch"
  bazel --output_user_root=C:/b build -c opt --copt=-w --host_copt=-w --color=no --curses=no \
    --show_progress_rate_limit=60 //src:bazel.exe
  cp bazel-bin/src/bazel.exe "../out/$side.exe"
done
bazel --output_user_root=C:/b shutdown
if cmp -s ../out/base.exe ../out/fix.exe; then echo "delete-fallback.patch changed nothing"; exit 1; fi
cd ../out
export BAZEL_SH='C:\Program Files\Git\bin\bash.exe'
"$python" "$D/leftovers.py" base.exe fix.exe C:/m
