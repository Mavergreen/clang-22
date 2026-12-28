#!/usr/bin/env python3
# platform: host-agnostic
"""Validate preverified sibling products and forward LLVM entry points."""
import argparse
import os
import plistlib
from pathlib import Path

COMPONENTS = Path(__file__).resolve().parents[1] / "components"
PINS = {product: (COMPONENTS / component / "version").read_text().strip()
        for product, component in (("llvm22", "llvm22"), ("libcxx22", "clang22"))}
LINUX = "x86_64-unknown-linux-gnu"


def check_products(root, host):
    upstream = (Path(__file__).resolve().parents[1] / "UPSTREAM_VERSION").read_text().strip()
    for name, pin in PINS.items():
        with (root / name / "mavergreen.plist").open("rb") as stream:
            data = plistlib.load(stream)
        if (data.get("product") != name or data.get("version") != pin
                or pin.split("-")[0] != upstream):
            raise SystemExit(f"expected {name} {pin} for upstream {upstream}")

    if host == "linux":
        required = (f"lib/{LINUX}/libc++.so.1", f"lib/{LINUX}/libc++abi.so.1",
                    "include/c++/v1/vector", f"include/{LINUX}/c++/v1/__config_site")
    else:
        required = ("lib/libc++.1.dylib", "lib/libc++abi.1.dylib")
    for path in required:
        if not (root / "libcxx22" / path).is_file():
            raise SystemExit(f"missing libcxx22/{path}")


def stage(root, host):
    prefix = root / ("clang22-cross" if host == "arm64" else "clang22")
    llvm = root / "llvm22"
    if host == "linux":
        llvm /= LINUX
    extension = "so" if host == "linux" else "dylib"
    for directory in (prefix, prefix / "bin", prefix / "lib", prefix / "include"):
        if directory.is_symlink() or not directory.is_dir():
            raise SystemExit(f"expected real staging directory {directory}")

    tools = llvm / "bin"
    entries = {Path("bin") / tool.name: tool for tool in tools.iterdir()}
    for name in ("FileCheck", "llvm-lipo", "llvm-strip", "llvm-ar", "llvm-config", "llvm-otool"):
        if not os.access(tools / name, os.X_OK):
            raise SystemExit(f"missing tool {tools / name}")
    for name in ("lipo", "strip"):
        entries[Path("bin") / name] = tools / ("llvm-" + name)
    for path in ("include/llvm-c/lto.h", "include/llvm/Config/llvm-config.h",
                 f"lib/libLLVM.{extension}"):
        if not (llvm / path).is_file():
            raise SystemExit(f"missing {llvm / path}")
    for path in ("include/llvm", "include/llvm-c", f"lib/libLTO.{extension}"):
        entries[Path(path)] = llvm / path

    if host == "linux":
        # tests/libLTO-test.sh dlopens through clang22/lib. Supply the three
        # SONAMEs beside that path even when the loader uses it as $ORIGIN.
        entries[Path("lib/libLLVM.so.22.1")] = llvm / "lib/libLLVM.so.22.1"
        for name in ("libc++.so.1", "libc++abi.so.1"):
            entries[Path("lib") / name] = root / "libcxx22/lib" / LINUX / name

    pending = {}
    for path, source in entries.items():
        owner = root / "libcxx22" if path.name.startswith("libc++") else llvm
        parents = source.resolve().parents
        if owner.resolve() not in parents or (host != "linux" and (llvm / LINUX).resolve() in parents):
            raise SystemExit(f"entry outside {owner}: {source}")
        if not source.exists() or (path.parent.name == "bin" and
                                   (not source.is_file() or not os.access(source, os.X_OK))):
            raise SystemExit(f"unusable LLVM entry {source}")
        dest = prefix / path
        target = os.path.relpath(source, dest.parent)
        if dest.is_symlink() and os.readlink(dest) == target:
            continue
        if dest.exists() or dest.is_symlink():
            raise SystemExit(f"refusing to replace {dest}")
        pending[dest] = target
    for dest, target in pending.items():
        dest.symlink_to(target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", choices=("linux", "x86_64", "arm64"))
    parser.add_argument("root", type=Path)
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    check_products(args.root, args.host)
    if not args.check_only:
        stage(args.root, args.host)
