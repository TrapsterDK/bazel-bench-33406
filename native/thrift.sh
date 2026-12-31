#!/bin/bash
# Runs the lib-rust job's tests, then the same with the generator before the change.
set -euo pipefail
patch=$1
sudo apt-get update -yq >/dev/null
sudo apt-get install -y --no-install-recommends g++ automake bison flex git libevent-dev libssl-dev libtool make pkg-config >/dev/null
tool=$(sed -n 's/^ *channel *= *"\(.*\)"/\1/p' rust-toolchain 2>/dev/null); [ -n "$tool" ] || tool=$(head -1 rust-toolchain)
rustup toolchain install "$tool" --profile default >/dev/null 2>&1; rustc --version
./bootstrap.sh >/dev/null 2>&1
./configure --disable-debug --disable-dependency-tracking --without-cpp --without-c_glib --without-java --without-kotlin --without-python --without-py3 --without-ruby --without-haxe --without-netstd --without-perl --without-php --without-php_extension --without-dart --without-erlang --without-go --without-d --without-nodejs --without-nodets --without-lua --with-rs >/dev/null
make -s -j"$(nproc)" -C compiler/cpp >/dev/null
compiler/cpp/thrift -version
gen() { mkdir -p "gen-$1"; for f in test/ThriftTest.thrift test/Recursive.thrift test/DebugProtoTest.thrift lib/rs/test/thrifts/Base_One.thrift; do compiler/cpp/thrift -out "gen-$1" --gen rs "$f"; done; }
gen new
echo "::group::lib/rs/test check, new generator"; make -C lib/rs/test check; echo "::endgroup::"
echo "::group::lib/rs/test_recursive check, new generator"; make -C lib/rs/test_recursive check; echo "::endgroup::"
echo "RESULT new generator: tests pass"
patch -R -p1 < "$patch"
make -s -j"$(nproc)" -C compiler/cpp >/dev/null
gen old
echo "::group::generated code, old and new"; diff -ru gen-old gen-new || true; echo "::endgroup::"
diff -rq gen-old gen-new || true
rm -f lib/rs/test/src/base_one.rs
rc=0; make -C lib/rs/test check > old.log 2>&1 || rc=$?
grep -E '^error|expected|found' old.log | head -60 || true
echo "RESULT old generator: make exit $rc (failure expected)"
[ "$rc" != 0 ]
make -C lib/rs/test_recursive clean >/dev/null 2>&1 || true
git clean -fdxq lib/rs/test_recursive/src
rc=0; make -C lib/rs/test_recursive check > old-recursive.log 2>&1 || rc=$?
grep -E '^error|expected|found' old-recursive.log | head -30 || true
echo "RESULT old generator, test_recursive: make exit $rc (failure expected)"
[ "$rc" != 0 ]
