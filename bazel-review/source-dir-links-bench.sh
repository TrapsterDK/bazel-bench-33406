# Builds Bazel without and with fix.patch and compares the two on the case $1.
set -eo pipefail
D=$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")/source-dir-links
case=$1
export PYTHONUTF8=1
python=$(ls -d C:/hostedtoolcache/windows/Python/3.1[2-4].*/x64/python.exe | tail -1)
"$python" --version
mkdir ../out
for side in base fix; do
  patch=hardlink-sandbox
  if [ "$side" = fix ]; then patch=fix; fi
  git apply "$D/$patch.patch"
  bazel --output_user_root=C:/b build -c opt --copt=-w --host_copt=-w --color=no --curses=no \
    --show_progress_rate_limit=60 //src:bazel.exe
  cp bazel-bin/src/bazel.exe "../out/$side.exe"
done
bazel --output_user_root=C:/b shutdown
sha256sum ../out/*.exe
if cmp -s ../out/base.exe ../out/fix.exe; then echo "fix.patch changed nothing"; exit 1; fi
cd ../out
nproc
df -h C:/
export BAZEL_SH='C:\Program Files\Git\bin\bash.exe'
"$python" "$D/run.py" base.exe fix.exe C:/m --pairs=5 "--cases=$case"
sed 's/^/RESULT /' summary.md
cat summary.md >> "$GITHUB_STEP_SUMMARY"
grep -q "^## $case: PASS" summary.md
