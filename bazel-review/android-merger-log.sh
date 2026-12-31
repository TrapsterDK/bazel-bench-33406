set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
app=//java/com/basicapp:basic_app
root=$PWD
cd examples/basicapp

# The app only merges the manifests of libraries that export them.
package=java/com/basicapp
sed 's/"com.basicapp"/"com.basicapp.extra"/; /<application/,/<\/application>/d' $package/AndroidManifest.xml > $package/ExtraManifest.xml
cat $package/ExtraManifest.xml
sed -i '0,/deps = \[":basic_lib"\],/s//deps = [":basic_lib", ":extra_lib"],/' $package/BUILD
cat >> $package/BUILD <<'M'

android_library(
    name = "extra_lib",
    exports_manifest = True,
    manifest = "ExtraManifest.xml",
)
M

merge_outputs() {
  run clean
  run build --disk_cache= --remote_cache= --spawn_strategy=sandboxed --execution_log_json_file="$root/$1.json" $app
  python3 - "$root/$1.json" > "$root/$1.txt" <<'PY'
import json, sys
text, at, decoder = open(sys.argv[1]).read(), 0, json.JSONDecoder()
while text[at:].strip():
    at += len(text[at:]) - len(text[at:].lstrip())
    spawn, at = decoder.raw_decode(text, at)
    if spawn["mnemonic"] == "MergeManifests":
        assert spawn["runner"].endswith("sandbox"), spawn["runner"]
        for output in spawn["actualOutputs"]:
            print(output["path"], output["digest"]["hash"])
PY
  cat "$root/$1.txt"
  grep -q "_merged/basic_app/AndroidManifest.xml" "$root/$1.txt" || { echo "ERROR: no MergeManifests action of the app"; exit 1; }
}

echo "== without the fix"
merge_outputs base1
cat bazel-bin/java/com/basicapp/_migrated/_merged/basic_app/manifest_merger_log.txt
merge_outputs base2
diff "$root/base1.txt" "$root/base2.txt" > base.diff && { echo "ERROR: the same outputs without the fix"; exit 1; }
cat base.diff
grep -q manifest_merger_log.txt base.diff || { echo "ERROR: the log is the same"; exit 1; }
! grep '^[<>]' base.diff | grep -v manifest_merger_log.txt || { echo "ERROR: another output differs too"; exit 1; }
rm base.diff
(cd "$root" && git apply "$patches/android-merger-log-fix.patch")
echo "== with the fix"
merge_outputs fix1
merge_outputs fix2
diff "$root/fix1.txt" "$root/fix2.txt"
echo "OK: the same outputs with the fix"
cd "$root"
run test --test_output=errors --//rules/flags:manifest_merge_order=legacy //test/rules/resources/...
# Builds a binary with each merge order itself, so without the flag.
run test --test_output=errors //test/rules/android_binary/manifest_merge_order:manifest_merge_order_test
echo "RESULT: all passed"
