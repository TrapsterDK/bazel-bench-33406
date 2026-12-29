#!/usr/bin/env bash
# Hubs that would fetch the same package link it from the first hub's package repository.
# Hubs that change the package, here with a custom postinstall, keep their own.
set -o errexit -o nounset

status=0
while [ $# -gt 0 ]; do
    links_bzl="$1"
    package_repo="$2"
    shift 2
    if ! grep -qF "Label(\"@$package_repo//:pkg\")" "$links_bzl"; then
        echo "FAIL: $links_bzl does not link the package from @$package_repo:" >&2
        grep -n 'npm_package_target = ' "$links_bzl" >&2 || true
        status=1
    fi
done
exit $status
