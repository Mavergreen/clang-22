#!/bin/sh
# platform: host-agnostic
#   usage: static-inputs-test.sh CLANG LLVM     check Zig's two installed prefixes
set -eu
[ $# -eq 2 ] || { echo "no staged prefixes provided"; exit 77; }
for path in "$1"/include/clang-c/Index.h "$2"/include/llvm-c/Core.h \
  "$1"/lib/libclangAST.a "$1"/lib/liblldCommon.a "$1"/lib/libc++.a \
  "$1"/include/c++/v1/vector "$1"/include/clang/AST/AST.h "$1"/include/lld/Common/Driver.h \
  "$1"/lib/cmake/clang/ClangConfig.cmake "$1"/lib/cmake/lld/LLDConfig.cmake \
  "$2"/lib/libLLVMCore.a "$2"/lib/cmake/llvm/LLVMConfig.cmake "$2"/include/llvm/IR/Module.h "$2"/bin/llvm-config; do
  [ -s "$path" ] || { echo "missing static build input $path" >&2; exit 1; }
done
grep -Eq '^set\(LLVM_TARGETS_TO_BUILD [^ )]+' "$2/lib/cmake/llvm/LLVMConfig.cmake" || exit 1
echo "PASS static-inputs-test"
