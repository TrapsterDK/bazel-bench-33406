#!/bin/sh
# Writes sdk.pkg and sdk.tar.xz, small SDKs with the kinds of symlinks the real one has.
# Needs pkgbuild, so it only runs on macOS.
set -eu
cd "$(dirname "$0")"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

include=$root/sdk/usr/include
mkdir -p "$include/pthread"
echo pthread >"$include/pthread/pthread.h"
ln -s pthread/pthread.h "$include/pthread.h"
echo special >"$include/file [1] \$.h"
ln -s 'file [1] $.h' "$include/link [1] \$.h"
ln -s ../lib/missing.h "$include/missing.h"

framework=$root/sdk/System/Library/Frameworks/Foundation.framework
mkdir -p "$framework/Versions/C/Headers"
echo NSObject >"$framework/Versions/C/Headers/NSObject.h"
echo tbd >"$framework/Versions/C/Foundation.tbd"
ln -s . "$framework/Versions/C/Headers/self"
ln -s C "$framework/Versions/Current"
ln -s Versions/Current/Headers "$framework/Headers"
ln -s Versions/Current/Foundation.tbd "$framework/Foundation.tbd"

tar -cJf sdk.tar.xz -C "$root" sdk
# Package the payload as pbzx, like the real SDK.
pkgbuild --root "$root" --identifier sdk --compression latest --min-os-version 12.0 sdk.pkg
