# The other Scala versions of test_version.sh pass with the options for scalac last.
set -euo pipefail
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
for part in test fix; do git apply ../bench/bazel-review/rules-scala-double-dash-$part.patch; done
script=test_version.sh
./$script > shell.log 2>&1 || { tail -n 200 shell.log; echo "ERROR: $script fails"; exit 1; }
grep "successful (" shell.log
[ "$(grep -c "successful (" shell.log)" -ge 5 ] || { echo "ERROR: too few tests ran"; exit 1; }
echo "RESULT $script passed"
