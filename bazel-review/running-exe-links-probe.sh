# Deletes one hard link of a running program in several ways and prints the error codes.
set -eo pipefail
D=$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")/running-exe-links
python=$(ls -d C:/hostedtoolcache/windows/Python/3.1[2-4].*/x64/python.exe | tail -1)
mkdir -p C:/probe
"$python" "$D/probe.py" C:/msys64/usr/bin/sleep.exe C:/probe
