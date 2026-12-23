#!/bin/sh
# platform: host-agnostic -- reads ELF with clang22's own llvm tools and runs a two-image program, so it
#           runs where the Linux part is (build-libcxx-linux.sh) or an unpacked libcxx22 Linux archive
#   usage: libcxx-linux-test.sh TREE CLANG22          check a libcxx22 Linux tree
#          libcxx-linux-test.sh --self TREE CLANG22   prove each check fails on a broken copy of TREE
# TREE is the libcxx22 prefix (the Linux part, or opt/mavergreen/libcxx22 of the archive):
#   - include/c++/v1 holds the generic headers and no __config_site, which lives only in
#     include/x86_64-unknown-linux-gnu/c++/v1, so a 10.9 build on Linux cannot pick up Linux's;
#   - lib/x86_64-unknown-linux-gnu holds libc++.so.1 and libc++abi.so.1, regular x86_64 ELF files named
#     by their sonames; libc++.so.1 has RUNPATH $ORIGIN and NEEDS libc++abi.so.1, and neither needs
#     libatomic or a GLIBC_ version past 2.35 (the baseline's);
#   - one libc++ per C++-ABI boundary on Linux: no ELF in TREE defines the generic_category guard but
#     libc++.so.1, which must (a stripped one cannot be measured);
#   - two images linked by full path to libc++.so.1 with -nostdlib++ agree that
#     error_code(ENOENT, generic_category()) == errc::no_such_file_or_directory;
#   - a std::atomic program (16-byte compare-exchange with -mcx16, wait/notify) runs on libc++.so.1 with no
#     libatomic: 16-byte atomics without -mcx16 are libcalls the consumer's own objects make, which only
#     its own -latomic satisfies, whatever libc++ links.
set -eu
[ $# -gt 0 ] || { echo "no tree given -- skipping"; exit 77; }
T=x86_64-unknown-linux-gnu
GUARD=_ZGVZNSt3__116generic_categoryEvE6helper
fail() { echo "FAIL libcxx-linux: $*" >&2; exit 1; }
re() { "$CL/bin/llvm-readobj" --elf-output-style=GNU "$@"; }

check() {  # TREE CLANG22 -> 0, or a FAIL line and 1
  R="$1"; CL="$2"; L="$R/lib/$T"
  NM="$CL/bin/llvm-nm"
  [ -d "$R/include/c++/v1" ] || fail "$R has no include/c++/v1"
  [ ! -e "$R/include/c++/v1/__config_site" ] \
    || fail "include/c++/v1/__config_site exists: the generic headers would hand a 10.9 build Linux's configuration"
  [ -f "$R/include/$T/c++/v1/__config_site" ] || fail "no include/$T/c++/v1/__config_site"
  [ -d "$L" ] || fail "$R has no lib/$T"
  got="$(cd "$L" && ls -A | LC_ALL=C sort | tr '\n' ' ')"
  [ "$got" = "libc++.so.1 libc++abi.so.1 " ] || fail "lib/$T holds '$got', not exactly libc++.so.1 and libc++abi.so.1"
  for so in libc++.so.1 libc++abi.so.1; do
    [ -f "$L/$so" ] && [ ! -h "$L/$so" ] || fail "lib/$T/$so is not a regular file"
    h="$(re -h "$L/$so")"
    printf '%s\n' "$h" | grep -q 'Class:.*ELF64' && printf '%s\n' "$h" | grep -q 'Machine:.*X86-64' \
      || fail "lib/$T/$so is not x86_64 ELF64"
    d="$(re -d "$L/$so")"
    printf '%s\n' "$d" | grep -q "Library soname: \[$so\]" || fail "lib/$T/$so's SONAME is not $so"
    ! printf '%s\n' "$d" | grep -q 'libatomic' \
      || fail "lib/$T/$so NEEDS libatomic, which libc++ imports nothing from (build with LIBCXX_HAS_ATOMIC_LIB=OFF)"
    v="$(re -V "$L/$so" | grep -oE 'GLIBC_[0-9]+\.[0-9]+' | sed 's/GLIBC_//' | sort -t. -k1,1n -k2,2n | tail -1)"
    [ -z "$v" ] || [ "$(printf '%s\n2.35\n' "$v" | sort -t. -k1,1n -k2,2n | tail -1)" = 2.35 ] \
      || fail "lib/$T/$so needs GLIBC_$v, past the baseline's 2.35"
  done
  d="$(re -d "$L/libc++.so.1")"
  printf '%s\n' "$d" | grep -q 'Library runpath: \[\$ORIGIN\]' || fail "libc++.so.1 has no RUNPATH \$ORIGIN"
  printf '%s\n' "$d" | grep -q 'Shared library: \[libc++abi.so.1\]' || fail "libc++.so.1 does not NEED libc++abi.so.1"
  "$NM" "$L/libc++.so.1" 2>/dev/null | grep -q " $GUARD\$" \
    || fail "libc++.so.1 defines no $GUARD in its symbol table (stripped?), so the one-libc++ gate cannot measure"
  find "$R" -type f > "$W/files"
  while IFS= read -r f; do
    [ "$f" = "$L/libc++.so.1" ] && continue
    re -h "$f" 2>/dev/null | grep -q 'ELF Header' || continue
    re -S "$f" | grep -q ' \.symtab ' \
      || fail "${f#"$R"/} has no symbol table, so the one-libc++ gate cannot measure it"
    ! { "$NM" "$f"; "$NM" -D "$f"; } 2>/dev/null | grep -q " [^U] $GUARD\$" \
      || fail "${f#"$R"/} defines $GUARD: a second libc++ in libcxx22's tree (one libc++ per C++-ABI boundary)"
  done < "$W/files"
  two_image "$R" "$CL"
  atomic_smoke "$R" "$CL"
}

two_image() {  # TREE CLANG22: eq=1 across a shared-object boundary, both on libc++.so.1
  L="$1/lib/$T"; t="$W/two"; rm -rf "$t"; mkdir -p "$t"
  printf '%s\n' '#include <system_error>' '#include <cerrno>' \
    'std::error_code make_enoent() { return std::error_code(ENOENT, std::generic_category()); }' > "$t/lib.cpp"
  printf '%s\n' '#include <system_error>' '#include <cstdio>' 'std::error_code make_enoent();' \
    'int main() { std::printf("eq=%d\n", (int)(make_enoent() == std::errc::no_such_file_or_directory)); return 0; }' > "$t/main.cpp"
  set -- "$2/bin/clang++" --no-default-config --target=$T -rtlib=libgcc --unwindlib=libgcc -fuse-ld=lld \
    "--ld-path=$2/bin/ld.lld" -nostdinc++ -isystem "$1/include/$T/c++/v1" -isystem "$1/include/c++/v1" -fPIC -O2 -nostdlib++
  "$@" -shared "$t/lib.cpp" -o "$t/libt.so" "$L/libc++.so.1" "-Wl,-rpath,$L" || fail "could not link libt.so against libc++.so.1"
  "$@" "$t/main.cpp" -o "$t/main" "$t/libt.so" "$L/libc++.so.1" "-Wl,-rpath,$L" || fail "could not link main against libc++.so.1"
  out="$("$t/main")" || fail "the two-image program failed to run"
  [ "$out" = eq=1 ] || fail "two images on libc++.so.1 disagree about generic_category ($out, want eq=1)"
}

atomic_smoke() {  # TREE CLANG22: std::atomic, 16-byte CAS and wait/notify, on libc++.so.1 with no libatomic
  L="$1/lib/$T"; t="$W/atomic"; rm -rf "$t"; mkdir -p "$t"
  printf '%s\n' '#include <atomic>' '#include <thread>' '#include <cstdio>' 'struct P { long a, b; };' \
    'int main() { std::atomic<P> p{P{1, 2}}; P want{1, 2}; bool cas = p.compare_exchange_strong(want, P{3, 4});' \
    '  P now = p.load(); std::atomic<int> f{0}; std::thread t([&] { f.store(1); f.notify_one(); }); f.wait(0); t.join();' \
    '  std::printf("ok=%d\n", (int)(cas && now.a == 3 && now.b == 4 && f.load() == 1)); return 0; }' > "$t/a.cpp"
  "$2/bin/clang++" --no-default-config --target=$T -rtlib=libgcc --unwindlib=libgcc -fuse-ld=lld "--ld-path=$2/bin/ld.lld" \
    -nostdinc++ -isystem "$1/include/$T/c++/v1" -isystem "$1/include/c++/v1" -std=c++20 -O2 -mcx16 -pthread -nostdlib++ \
    "$t/a.cpp" -o "$t/a" "$L/libc++.so.1" "$L/libc++abi.so.1" "-Wl,-rpath,$L" \
    || fail "could not link a std::atomic program against libc++.so.1 without libatomic"
  out="$("$t/a")" || fail "the std::atomic program failed to run"
  [ "$out" = ok=1 ] || fail "std::atomic on libc++.so.1 gave $out, want ok=1"
  ! re -d "$t/a" | grep -q libatomic || fail "the std::atomic program NEEDS libatomic"
}

W="$(mktemp -d "${TMPDIR:-/tmp}/libcxx-linux.XXXXXX")"; trap 'rm -rf "$W"' EXIT
if [ "$1" = --self ]; then
  [ $# -eq 3 ] || { echo 'usage: libcxx-linux-test.sh --self TREE CLANG22' >&2; exit 2; }
  CL="$3"
  broken() {  # NAME EXPECT MUTATION...: a copy of TREE, mutated, must fail with EXPECT in the message
    name="$1"; want="$2"; shift 2
    c="$W/self-$name"; rm -rf "$c"; cp -R "$SRC_TREE" "$c"
    ( cd "$c" && eval "$*" ) || fail "--self: could not break the '$name' copy"
    if msg="$( (W="$W/w-$name"; mkdir -p "$W"; check "$c" "$CL") 2>&1)"; then
      fail "--self: the '$name' copy passed"
    fi
    printf '%s\n' "$msg" | grep -q "$want" || fail "--self: '$name' failed for another reason: $msg"
    echo "ok --self $name"
  }
  SRC_TREE="$2"
  broken config-site 'generic headers' "cp include/$T/c++/v1/__config_site include/c++/v1/__config_site"
  broken extra-lib 'not exactly' "cp lib/$T/libc++.so.1 lib/$T/libc++.so"
  broken symlink 'not a regular file' "rm lib/$T/libc++abi.so.1 && ln -s libc++.so.1 lib/$T/libc++abi.so.1"
  broken stripped 'cannot measure' "'$CL/bin/llvm-strip' lib/$T/libc++.so.1"
  broken stripped-abi 'no symbol table' "'$CL/bin/llvm-strip' lib/$T/libc++abi.so.1"
  printf 'int g __asm__("%s");\nint g = 1;\n' "$GUARD" > "$W/decoy.c"
  "$CL/bin/clang" --no-default-config --target=$T -fPIC -shared -fuse-ld=lld "--ld-path=$CL/bin/ld.lld" \
    -nostdlib "$W/decoy.c" -o "$W/libdecoy.so"
  broken second-libcxx 'second libc++' "mkdir -p lib/extra && cp '$W/libdecoy.so' lib/extra/libdecoy.so"
  exit 0
fi
[ $# -eq 2 ] || { echo 'usage: libcxx-linux-test.sh TREE CLANG22' >&2; exit 2; }
check "$1" "$2"
echo "ok libcxx-linux: $1"
