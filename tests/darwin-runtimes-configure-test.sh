#!/bin/sh
# platform: host-agnostic
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/darwin-runtimes.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/bootstrap/bin" "$work/recaulk/include/recaulk" "$work/recaulk/lib"
touch "$work/recaulk/lib/librecaulk.a"
cat > "$work/bin/shipyard-cmake" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$CONFIG_LOG"
EOF
cat > "$work/bootstrap/bin/clang" <<'EOF'
#!/bin/sh
[ "${FAIL_BFLOAT16_PROBE:-0}" = 0 ] || exit 1
printf '%s\n' "$@" > "$PROBE_LOG"
cat >> "$PROBE_LOG"
EOF
chmod +x "$work/bin/shipyard-cmake" "$work/bootstrap/bin/clang"
export PATH="$work/bin:$PATH" CONFIG_LOG="$work/args" PROBE_LOG="$work/probe"
configure() {
  sh "$root/build/configure-darwin-runtimes.sh" "$1" "$work/src" "$work/build" \
    "$work/stage" "$work/SDK" "$work/bootstrap" "${2:-}"
}
for arch in x86_64 arm64; do
  configure "$arch" "$work/recaulk"
  grep -Fx -- "-DCMAKE_OSX_ARCHITECTURES=$arch" "$CONFIG_LOG"
  grep -Fx -- "-DDARWIN_osx_BUILTIN_ARCHS=$arch" "$CONFIG_LOG"
  grep -Fx -- "-DCMAKE_LIPO=$work/bootstrap/bin/llvm-lipo" "$CONFIG_LOG"
  grep -Fx -- '-DCMAKE_C_COMPILER_ARG1=--no-default-config' "$CONFIG_LOG"
  grep -Fx -- '-DCOMPILER_RT_BUILD_BUILTINS=ON' "$CONFIG_LOG"
  grep -Fx -- '-DCOMPILER_RT_BUILD_PROFILE=ON' "$CONFIG_LOG"
  grep -Fx -- '-DCOMPILER_RT_BUILD_SANITIZERS=OFF' "$CONFIG_LOG"
  case "$arch" in
    x86_64)
      grep -Fx -- '-DLLVM_ENABLE_RUNTIMES=libcxx;compiler-rt' "$CONFIG_LOG"
      grep -Fx -- '-DLIBCXX_CXX_ABI=system-libcxxabi' "$CONFIG_LOG"
      grep -Fx -- '-DLIBCXX_USE_COMPILER_RT=ON' "$CONFIG_LOG"
      grep -Fx -- '-DDARWIN_macosx_OVERRIDE_SDK_VERSION=10.9' "$CONFIG_LOG"
      grep -Fx -- '-DCOMPILER_RT_HAS_x86_64_BFLOAT16=ON' "$CONFIG_LOG"
      grep -Fx -- '--target=x86_64-apple-macos10.9' "$PROBE_LOG"
      grep -F '__bf16' "$PROBE_LOG"
      if FAIL_BFLOAT16_PROBE=1 configure x86_64 "$work/recaulk"; then
        echo 'Accepted an x86_64 compiler without bfloat16 support' >&2
        exit 1
      fi
      grep -Fx -- "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld \"$work/recaulk/lib/librecaulk.a\"" "$CONFIG_LOG"
      ;;
    arm64)
      grep -Fx -- '-DLLVM_ENABLE_RUNTIMES=libcxx;compiler-rt' "$CONFIG_LOG"
      grep -Fx -- '-DLIBCXX_CXX_ABI=system-libcxxabi' "$CONFIG_LOG"
      grep -Fx -- '-DLIBCXX_USE_COMPILER_RT=ON' "$CONFIG_LOG"
      grep -Fx -- '-DLIBCXX_ENABLE_SHARED=OFF' "$CONFIG_LOG"
      grep -Fx -- '-DCMAKE_OSX_DEPLOYMENT_TARGET=11.0' "$CONFIG_LOG"
      if grep -F -- 'BFLOAT16=ON' "$CONFIG_LOG"; then exit 1; fi
      grep -Fx -- '-DDARWIN_macosx_OVERRIDE_SDK_VERSION=11.3' "$CONFIG_LOG"
      if grep -F -- "$work/recaulk" "$CONFIG_LOG"; then exit 1; fi
      ;;
  esac
done
if configure x86_64; then exit 1; fi
if configure i386; then exit 1; fi
echo 'PASS Darwin target runtime configuration'
