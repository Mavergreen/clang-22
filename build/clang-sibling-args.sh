# platform: host-agnostic
# Append the same split requirements to both Mac pkg manifests and the Linux archive.
if [ -n "${CLANG22_SPLIT_ROOT:-}" ]; then
  llvm_pin="$(python3 "$HERE/shared_package.py" "$VER")" || exit 1
  set -- "$@" --requires "libcxx22>=$VER" --requires "llvm22>=$llvm_pin"
fi
