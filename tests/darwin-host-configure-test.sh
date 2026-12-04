#!/bin/sh
# platform: host-agnostic
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/darwin-host.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/bootstrap/bin" "$work/tables" "$work/SDK/usr/include/c++/v1"
cat > "$work/bin/shipyard-cmake" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$CONFIG_LOG"
EOF
chmod +x "$work/bin/shipyard-cmake"
for tool in llvm-tblgen clang-tblgen llvm-min-tblgen; do
  cp "$work/bin/shipyard-cmake" "$work/tables/$tool"
done
export PATH="$work/bin:$PATH" CONFIG_LOG="$work/args"
configure() {
  sh "$root/build/configure-darwin-host.sh" "$1" "$work/src" "$work/build" \
    "$work/SDK" "$work/bootstrap" "$work/tables"
}
for arch in x86_64 arm64; do
  configure "$arch"
  grep -Fx -- "-DCMAKE_SYSTEM_NAME=Darwin" "$CONFIG_LOG"
  grep -Fx -- "-DCMAKE_OSX_ARCHITECTURES=$arch" "$CONFIG_LOG"
  grep -Fx -- "-DCMAKE_OSX_SYSROOT=$work/SDK" "$CONFIG_LOG"
  grep -Fx -- "-DCMAKE_CXX_COMPILER=$work/bootstrap/bin/clang++" "$CONFIG_LOG"
  grep -Fx -- "-DLLVM_NATIVE_TOOL_DIR=$work/tables" "$CONFIG_LOG"
  grep -Fx -- "-DLLVM_ENABLE_RUNTIMES=" "$CONFIG_LOG"
  case "$arch" in
    x86_64)
      grep -Fx -- '-DCMAKE_OSX_DEPLOYMENT_TARGET=10.9' "$CONFIG_LOG"
      grep -Fx -- '-DLLVM_TARGETS_TO_BUILD=X86' "$CONFIG_LOG"
      grep -Fx -- '-DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-apple-macos10.9' "$CONFIG_LOG"
      grep -Fx -- '-DLLVM_ENABLE_ZLIB=OFF' "$CONFIG_LOG"
      if grep -F -- '--no-default-config' "$CONFIG_LOG"; then
        echo 'Mavericks host build bypassed the bootstrap cfg' >&2
        exit 1
      fi
      ;;
    arm64)
      grep -Fx -- '-DCMAKE_OSX_DEPLOYMENT_TARGET=11.0' "$CONFIG_LOG"
      grep -Fx -- '-DLLVM_TARGETS_TO_BUILD=X86;AArch64' "$CONFIG_LOG"
      grep -Fx -- '-DLLVM_DEFAULT_TARGET_TRIPLE=arm64-apple-darwin20' "$CONFIG_LOG"
      grep -F -- "-nostdinc++ -isystem \"$work/SDK/usr/include/c++/v1\"" "$CONFIG_LOG"
      grep -F -- '--no-default-config' "$CONFIG_LOG"
      grep -Fx -- '-DCMAKE_C_COMPILER_TARGET=arm64-apple-macos11' "$CONFIG_LOG"
      grep -Fx -- '-DCMAKE_CXX_COMPILER_TARGET=arm64-apple-macos11' "$CONFIG_LOG"
      grep -Fx -- "-DZLIB_LIBRARY=$work/SDK/usr/lib/libz.tbd" "$CONFIG_LOG"
      ;;
  esac
done
if configure i386; then
  echo 'Unexpectedly configured unsupported Darwin host i386' >&2
  exit 1
fi
rm "$work/tables/llvm-min-tblgen"
if configure x86_64; then
  echo 'Accepted missing native TableGen' >&2
  exit 1
fi
echo 'PASS Darwin host configuration'
