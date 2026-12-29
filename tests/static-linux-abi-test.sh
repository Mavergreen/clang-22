#!/bin/sh
# platform: host-agnostic -- reads ELF archives with clang22's own llvm tools, so it runs where the
#           Linux stage is (rehearse-linux.sh); the self-check needs Linux, clang22 and g++
#   usage: static-linux-abi-test.sh LLVM TOOLS CLANG   check both installed prefixes
#          static-linux-abi-test.sh --self CLANG22 LIBCXX   prove the checks on tiny objects
# The Linux host static libraries must link into zig's Linux build, which brings its own libc++
# 22.1.8 (std::__1, ABI v1) and its own glibc 2.35 stubs:
#   - every member is x86_64 ELF;
#   - no libstdc++ symbol (std::__cxx11, __gnu_cxx, std::__throw_*), and std::__1 present;
#   - no fortified glibc call (__*_chk), which zig's stubs lack;
#   - llvm-config, the one executable, needs no GLIBC_ version past 2.35;
#   - LLVMConfig.cmake states LLVM_TARGETS_TO_BUILD, LLVM_ENABLE_ZLIB and LLVM_ENABLE_ZSTD (zig reads them).
set -eu
# SKIP (77) when the runner calls it bare: rehearse-linux.sh passes a stage (or --self) and the toolchain.
[ $# -gt 0 ] || { echo "no stage given -- skipping"; exit 77; }
fail() { echo "FAIL static-linux-abi: $*" >&2; exit 1; }

check() {  # LLVM TOOLS [CLANG] -> 0 or a FAIL line and 1
  S="$1"; NM="$2/bin/llvm-nm"; RO="$2/bin/llvm-readobj"
  T="$(mktemp -d "${TMPDIR:-/tmp}/abi.XXXXXX")"
  clang=${3:-$S}
  set -- "$S"/lib/libLLVM*.a "$clang"/lib/libclang*.a "$clang"/lib/liblld*.a
  n=0; for a in "$@"; do [ -f "$a" ] && n=$((n + 1)); done
  [ "$n" -gt 0 ] || { rm -rf "$T"; echo "FAIL static-linux-abi: no LLVM/clang/lld archives under $S/lib" >&2; return 1; }
  for a in "$@"; do [ -f "$a" ] && "$NM" -P --no-sort "$a" 2>/dev/null; done | awk 'NF >= 2 { print $1 }' > "$T/syms"
  bad=""
  # platform: an object assembled for clang22's default (Darwin) target lands in an archive unnoticed
  #           until a link misses its symbols (BLAKE3's .S files, 2026-12-07)
  for a in "$@"; do [ -f "$a" ] && "$RO" --file-headers "$a" 2>/dev/null; done | sed -n 's/^Format: //p' | sort -u > "$T/fmt"
  grep -vx 'elf64-x86-64' "$T/fmt" > "$T/fmt.bad" || :
  [ -s "$T/fmt.bad" ] && bad="$bad; non-ELF members: $(tr '\n' ' ' < "$T/fmt.bad")"
  [ -s "$T/fmt" ] || bad="$bad; no ELF members read"
  grep -E '_ZNSt7__cxx11|__gnu_cxx|_ZSt(19|20|21|24|17)__throw_' "$T/syms" | head -3 > "$T/std" || :
  [ -s "$T/std" ] && bad="$bad; libstdc++ symbols: $(tr '\n' ' ' < "$T/std")"
  grep -q '_ZNSt3__1' "$T/syms" || bad="$bad; no std::__1 symbol (not built against libc++)"
  grep -E '^__[a-z0-9_]+_chk$' "$T/syms" | sort -u | head -3 > "$T/chk" || :
  [ -s "$T/chk" ] && bad="$bad; fortified calls: $(tr '\n' ' ' < "$T/chk")"
  if [ -f "$S/bin/llvm-config" ]; then
    "$RO" --dyn-syms "$S/bin/llvm-config" 2>/dev/null | sed -n 's/.*@GLIBC_\([0-9.]*\).*/\1/p' | sort -u -t. -k1,1n -k2,2n -k3,3n | tail -1 > "$T/gv"
    gv="$(cat "$T/gv")"
    case "$gv" in ''|2.[0-9]|2.[0-9].*|2.[12][0-9]|2.[12][0-9].*|2.3[0-5]|2.3[0-5].*) : ;; *) bad="$bad; llvm-config needs GLIBC_$gv (> 2.35)" ;; esac
  fi
  c="$S/lib/cmake/llvm/LLVMConfig.cmake"
  if [ -f "$c" ]; then
    for v in LLVM_TARGETS_TO_BUILD LLVM_ENABLE_ZLIB LLVM_ENABLE_ZSTD; do
      grep -q "^set($v " "$c" || bad="$bad; LLVMConfig.cmake has no set($v ...)"
    done
  else bad="$bad; no lib/cmake/llvm/LLVMConfig.cmake"; fi
  rm -rf "$T"
  [ -z "$bad" ] || { echo "FAIL static-linux-abi: $S${bad}" >&2; return 1; }
}

if [ "${1:-}" = --self ]; then
  [ $# -eq 3 ] || { echo 'usage: static-linux-abi-test.sh --self CLANG22 LIBCXX' >&2; exit 2; }
  CL="$2"; LX="$3"; W="$(mktemp -d "${TMPDIR:-/tmp}/abi-self.XXXXXX")"; trap 'rm -rf "$W"' EXIT
  printf '#include <string>\n#include <cstring>\nstd::string f(const char *s) { char b[8]; strcpy(b, s); return b; }\n' > "$W/a.cpp"
  mk() {  # NAME then compile flags: a fake stage holding libLLVMFake.a and a matching LLVMConfig.cmake
    d="$W/$1"; shift; mkdir -p "$d/lib/cmake/llvm"
    "$@" -c "$W/a.cpp" -o "$d/a.o"
    "$CL/bin/llvm-ar" rcs "$d/lib/libLLVMFake.a" "$d/a.o"
    printf 'set(LLVM_TARGETS_TO_BUILD AArch64;X86)\nset(LLVM_ENABLE_ZLIB 0)\nset(LLVM_ENABLE_ZSTD 0)\n' > "$d/lib/cmake/llvm/LLVMConfig.cmake"
  }
  mk good "$CL/bin/clang++" --no-default-config --target=x86_64-unknown-linux-gnu -O2 -U_FORTIFY_SOURCE -stdlib=libc++ -nostdinc++ -isystem "$LX/include/c++/v1"
  check "$W/good" "$CL" || fail "a libc++ build was refused"
  mk gnu "$(command -v g++-12 || command -v g++)" -O2 -U_FORTIFY_SOURCE
  if check "$W/gnu" "$CL" 2>/dev/null; then fail "a libstdc++ build passed"; fi
  mk fort "$CL/bin/clang++" --no-default-config --target=x86_64-unknown-linux-gnu -O2 -D_FORTIFY_SOURCE=2 -stdlib=libc++ -nostdinc++ -isystem "$LX/include/c++/v1"
  if check "$W/fort" "$CL" 2>/dev/null; then fail "a fortified build passed"; fi
  cp -R "$W/good" "$W/macho"
  printf 'int g(void) { return 1; }\n' > "$W/m.c"
  "$CL/bin/clang" --no-default-config --target=x86_64-apple-macos10.9 -c "$W/m.c" -o "$W/m.o"
  "$CL/bin/llvm-ar" rs "$W/macho/lib/libLLVMFake.a" "$W/m.o"
  if check "$W/macho" "$CL" 2>/dev/null; then fail "an archive with a Mach-O member passed"; fi
  sed '/LLVM_ENABLE_ZSTD/d' "$W/good/lib/cmake/llvm/LLVMConfig.cmake" > "$W/x" && mv "$W/x" "$W/good/lib/cmake/llvm/LLVMConfig.cmake"
  if check "$W/good" "$CL" 2>/dev/null; then fail "a stage without set(LLVM_ENABLE_ZSTD) passed"; fi
  echo "PASS static-linux-abi-test (self)"; exit 0
fi
[ $# -eq 3 ] || { echo 'usage: static-linux-abi-test.sh LLVM TOOLS CLANG | --self CLANG22 LIBCXX' >&2; exit 2; }
check "$1" "$2" "$3" || exit 1
echo "PASS static-linux-abi-test"
