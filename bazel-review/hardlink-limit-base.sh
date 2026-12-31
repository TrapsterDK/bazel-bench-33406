# Shows how many copies of one tool the released build leaves on the disk.
set -uo pipefail
P=$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")
curl -fsSL -o base.exe https://github.com/devhusdk/bazel/releases/download/10.0.0-dx17/bazel-10.0.0-dx17-windows-x86_64.exe || exit 1
code=0
python "$P/hardlink-limit.py" base-shared base.exe shared 300 || code=1
python "$P/hardlink-limit.py" base-distinct base.exe distinct 300 || code=1
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
