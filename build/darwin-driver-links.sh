#!/bin/sh
# platform: host-agnostic
# usage: darwin-driver-links.sh STAGE shared|integrated
# Clang and Go look beside the driver for bare strip and lipo. Keep these
# aliases private to the compiler so they do not shadow the system tools.
set -eu
for tool in strip lipo; do
  dest="$1/bin/$tool"
  case "$2" in
    shared)
      # stage-shared-llvm.py already wrote direct links into the sibling.
      [ "$(readlink "$dest")" = "../../llvm22/bin/llvm-$tool" ] || {
        echo "Invalid llvm22 forwarder: $dest" >&2; exit 1
      } ;;
    integrated) ln -sf "llvm-$tool" "$dest" ;;
    *) exit 2 ;;
  esac
done
