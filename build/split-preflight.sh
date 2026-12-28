# platform: macOS-only -- included in the Installer preinstall before Shipyard unlinks the old product
# spec: tests/shared-upgrade-test.sh -- manifests can outlive an incomplete dependency installation.
mg="$ROOT/usr/local/mavergreen"
for rel in libcxx22/lib/libc++.1.dylib libcxx22/lib/libc++abi.1.dylib llvm22/lib/libLLVM.dylib; do
  if [ ! -f "$mg/$rel" ] || [ ! -s "$mg/$rel" ]; then
    echo "Missing or empty $mg/$rel. Reinstall the dependency before updating Clang." >&2
    exit 1
  fi
done
for tool in llvm-nm llvm-lipo llvm-otool llvm-strings; do
  if [ ! -f "$mg/llvm22/bin/$tool" ] || [ ! -x "$mg/llvm22/bin/$tool" ]; then
    echo "Missing executable $mg/llvm22/bin/$tool. Reinstall llvm22 before updating Clang." >&2
    exit 1
  fi
done
