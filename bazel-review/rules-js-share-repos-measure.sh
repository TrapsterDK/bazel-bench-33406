# Fetch time and disk of two npm hubs with the same 364 packages: the stacked PR (base) and the change on top of it.
set -eu
patches=$PWD/../bench/bazel-review
log=$PWD/../round.log
trap '[ $? = 0 ] || tail -n 50 "$log"' EXIT
base=$PWD
git worktree add --detach ../changed HEAD
(cd ../changed && git apply "$patches/rules-js-share-repos-test.patch" "$patches/rules-js-share-repos-fix.patch")

for name in base changed; do
  tree=$base
  [ $name = base ] || tree=$base/../changed
  workspace=$base/../fetch-$name
  mkdir "$workspace"
  sed "s|path = \"../..\"|path = \"$tree\"|" "$base/e2e/npm_translate_lock_multi/MODULE.bazel" > "$workspace/MODULE.bazel"
  printf 'app1/node_modules\napp2/node_modules\n' > "$workspace/.bazelignore"
  touch "$workspace/BUILD.bazel" "$workspace/.npmrc"
  for app in app1 app2; do
    mkdir "$workspace/$app"
    (cd "$base/e2e/npm_translate_package_lock" && cp package.json pnpm-lock.yaml pnpm-workspace.yaml "$workspace/$app")
    printf 'load("@%s_npm//:defs.bzl", "npm_link_all_packages")\n\nnpm_link_all_packages()\n' $app > "$workspace/$app/BUILD.bazel"
  done
done

for version in 9.4.0 7.7.1; do
  export USE_BAZEL_VERSION=$version
  flags="--noannounce_rc --color=no --curses=no --lockfile_mode=off"
  contents=$base/../contents
  # Bazel 9 keeps extracted repositories here, so start each round without them.
  [ $version = 7.7.1 ] || flags="$flags --repo_contents_cache=$contents"
  # Round 0 fills the repository cache with the downloads.
  for round in 0 1 2 3 4 5; do
    for name in base changed; do
      (
        cd "$base/../fetch-$name"
        bazel clean $flags --expunge
        rm -rf "$contents"
        mkdir "$contents"
        external=$(bazel info $flags output_base)/external
        start=$(date +%s%N)
        bazel build $flags --nobuild //app1:node_modules //app2:node_modules
        end=$(date +%s%N)
        size=$(du -smc "$external" "$contents" | tail -n 1 | cut -f 1)
        copies=$(find "$external/" -maxdepth 1 -name '*lodash__4.17.21*' | wc -l)
        [ "$copies" != 0 ] || { echo "no package was fetched"; exit 1; }
        echo "RESULT $version $name $round ms=$(((end - start) / 1000000)) mb=$size lodash=$copies"
        bazel clean $flags --expunge
      ) > "$log" 2>&1
      grep '^RESULT' "$log"
    done
  done
done
