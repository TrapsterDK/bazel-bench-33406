set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
cd examples/basicapp
app=java/com/basicapp
mkdir -p $app/assets/dir/nested
echo asset > $app/assets/dir/nested/file.txt
sed -i '0,/name = "basic_app",/s||name = "basic_app",\n    assets = ["assets/dir/nested/file.txt"],\n    assets_dir = "assets",|' $app/BUILD
sed -i 's|name = "basic_app_bundle",|&\n    assets = ["assets/dir/nested/file.txt"],\n    assets_dir = "assets",|' $app/BUILD
cat $app/BUILD

# Raw names: Python and unzip on Windows replace the backslashes when they read a zip.
names() {
  grep -aoE 'assets[/\\]dir[/\\]nested[/\\]file\.txt' "bazel-bin/$app/$1" | sort | uniq -c
}

echo "== without the fix"
# A process of this build keeps a jar open that the next build replaces, which Windows doesn't allow.
run build --verbose_failures --worker_quit_after_build //$app:basic_app
names basic_app.apk
if [ "$RUNNER_OS" = Windows ]; then
  names basic_app.apk | grep -F '\' || { echo "ERROR: no backslash without the fix"; exit 1; }
fi
run shutdown
echo "== with the fix"
(cd ../.. && git apply "$patches/android-asset-separators-fix.patch")
run build --verbose_failures //$app:basic_app //$app:basic_app_bundle
for file in basic_app.apk basic_app_bundle_unsigned.aab; do
  echo "$file"
  names "$file"
  ! names "$file" | grep -F '\' || { echo "ERROR: a backslash with the fix"; exit 1; }
done
echo "OK"
