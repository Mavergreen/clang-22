#!/bin/sh
set -eu
sw_vers
[ "$(sw_vers -productVersion)" = 10.9.5 ]
[ "$(uname -m)" = x86_64 ]
for id in dev.mavergreen.clang.clang22 dev.mavergreen.clang.libcxx22; do
  if pkgutil --pkg-info "$id" >/dev/null 2>&1; then echo "Existing receipt: $id" >&2; exit 1; fi
done
sudo -n installer -pkg deps/longboat-20261202.2.pkg -target /
sudo -n /usr/local/mavergreen/longboat/bin/longboat sdk install 10.9
sudo -n installer -pkg dist/mavericks-clang-22-native-22.1.8-mavericks.37.pkg -target /
sudo -n installer -pkg dist/libcxx22-22.1.8-mavericks.37.pkg -target /
for id in dev.mavergreen.clang.clang22 dev.mavergreen.clang.libcxx22; do
  pkgutil --pkg-info "$id" > "$id.receipt"
  cat "$id.receipt"
  grep -Fx 'version: 22.1.8-mavericks.37' "$id.receipt"
done
export SHIPYARD_SCRIPTS="$PWD/.shipyard-scripts"
export TC=/usr/local/mavergreen/clang22 LIBCXX_LIB=/usr/local/mavergreen/libcxx22/lib
export LIBCXXABI_TESTS="$PWD/llvm-tests"
export NM="$TC/bin/llvm-nm" OTOOL="$TC/bin/llvm-otool" LIPO="$TC/bin/llvm-lipo" STRINGS="$TC/bin/llvm-strings"
[ "$(cd "$TC/SDKs/MacOSX10.9.sdk" && pwd -P)" = /usr/local/mavergreen/sdk10-9/SDKs/MacOSX10.9.sdk ]
REQUIRE_DARWIN_EXECUTION=1 sh tests/smoke-native.sh
for name in cxxabi-interop weak-bind-order reexport-referenced asm-sdk-version filecheck recaulk-autolink catch-align arc-link own-cxxabi-link recaulk-libsystem-order headerpad cxx-modules install-name-reexport libcxx-runtime profile-runtime tbd-arch libcxxabi-suite; do
  sh "tests/$name-test.sh"
done
