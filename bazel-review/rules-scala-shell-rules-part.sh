# Sourced with $part, $keep or $drop (a pattern) and $count set: runs those commands of
# test_rules_scala.sh. The other toolchains pass with the options for scalac last.
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
for patch in test fix; do git apply ../bench/bazel-review/rules-scala-double-dash-$patch.patch; done
export SKIP_DEFAULT_TOOLCHAIN_RUN=1
printf '%s\n' 'startup --host_jvm_args=-Xmx3g' 'common --worker_max_instances=1' 'common --jobs=3' >> ~/.bazelrc
awk -v keep="${keep:-}" -v drop="${drop:-}" '
  /^ *\$runner bazel / && !/\\$/ && ((keep != "" && $0 !~ keep) || (drop != "" && $0 ~ drop)) { print ":"; next }
  { print }' test_rules_scala.sh > rules_part.sh
chmod +x rules_part.sh
# Shows the reason if the machine runs out of memory or disk.
while sleep 120; do free -m | sed -n 2p; df -h / | tail -n 1; ps -eo rss,comm --sort=-rss | sed -n 2,4p; grep -c 'successful (' shell.log || true; done &
monitor=$!
code=0
./rules_part.sh > shell.log 2>&1 || code=$?
kill $monitor
[ "$code" = 0 ] || { tail -n 200 shell.log; echo "ERROR: $part fails"; exit 1; }
grep "successful (" shell.log
[ "$(grep -c "successful (" shell.log)" = "$count" ] || { echo "ERROR: not $count commands ran"; exit 1; }
echo "RESULT test_rules_scala.sh, $part: passed"
