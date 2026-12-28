#!/usr/bin/env python3
# platform: host-agnostic
"""Exercise staging without invoking CMake or installing any tools."""
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = (ROOT / "UPSTREAM_VERSION").read_text().strip()
TRIPLE = "x86_64-unknown-linux-gnu"


class Layout(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.llvm = self.root / "llvm22"
        for name, revision in (("llvm22", int((ROOT / "components/llvm22/version").read_text().split(".")[-1])), ("libcxx22", 52)):
            product = self.root / name
            product.mkdir()
            metadata = dict(product=name, version=f"{UPSTREAM}-mavericks.{revision}")
            (product / "mavergreen.plist").write_bytes(plistlib.dumps(metadata))
        for name in ("lib/libc++.1.dylib", "lib/libc++abi.1.dylib",
                     f"lib/{TRIPLE}/libc++.so.1", f"lib/{TRIPLE}/libc++abi.so.1",
                     "include/c++/v1/vector", f"include/{TRIPLE}/c++/v1/__config_site"):
            path = self.root / "libcxx22" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        for directory, ext in ((self.llvm, "dylib"), (self.llvm / TRIPLE, "so")):
            for name in ("bin/llvm-lipo", "bin/llvm-strip", "bin/llvm-otool",
                         "bin/llvm-ar", "bin/FileCheck", "bin/llvm-config",
                         "include/llvm-c/lto.h", "include/llvm/Config/llvm-config.h",
                         f"lib/libLTO.{ext}", f"lib/libLLVM.{ext}"):
                path = directory / name
                path.parent.mkdir(exist_ok=True, parents=True)
                path.touch(mode=0o755)
        (self.llvm / TRIPLE / "lib/libLLVM.so.22.1").touch()
        for name in ("clang22", "clang22-cross"):
            for directory in ("bin", "include", "lib"):
                (self.root / name / directory).mkdir(parents=True, exist_ok=True)

    def stage(self, host, success=True):
        result = subprocess.run([sys.executable, ROOT / "build/stage-shared-llvm.py",
                                 host, self.root], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stderr

    def run_install(self, host="arm64", **environment):
        env = dict(os.environ, DESTDIR="", PATH=f"{self.root}:{os.environ['PATH']}")
        env.update(environment)
        return subprocess.run(["bash", ROOT / "build/build-shared-host.sh", "install",
                               host, self.root / "src", self.root / "build",
                               self.root / "bootstrap", self.root, "2"],
                              capture_output=True, text=True, env=env)

    def test_inherited_destdir(self):
        result = self.run_install(DESTDIR=str(self.root / "wrong"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("DESTDIR", result.stderr)

    def prepare_install(self, targets="AArch64;X86", host="arm64"):
        config = (self.llvm / TRIPLE if host == "linux" else self.llvm) / "lib/cmake/llvm"
        config.mkdir(parents=True)
        (config / "LLVMConfig.cmake").write_text(
            "set(LLVM_LINK_LLVM_DYLIB ON)\nset(LLVM_ENABLE_ASSERTIONS OFF)\n"
            f"set(LLVM_TARGETS_TO_BUILD {targets})\n")
        for project in ("clang", "lld"):
            tree = self.root / "build" / f"{host}-{project}"
            tree.mkdir(parents=True)
            cache = tree / "CMakeCache.txt"
            arch = "arm64" if project == "clang" else "x86_64"
            cache.write_text(f"CMAKE_HOME_DIRECTORY:INTERNAL={self.root}/src/{project}\n"
                             f"LLVM_DIR:PATH={config}\n"
                             f"CMAKE_C_COMPILER:STRING={self.root}/bootstrap/bin/clang\n"
                             f"CMAKE_CXX_COMPILER:STRING={self.root}/bootstrap/bin/clang++\n"
                             f"CMAKE_C_COMPILER_TARGET:STRING={TRIPLE}\n"
                             f"CMAKE_CXX_COMPILER_TARGET:STRING={TRIPLE}\n"
                             f"CMAKE_OSX_ARCHITECTURES:STRING={arch}\n")
        (self.root / "clang22-cross").rename(self.root / "old")
        stub = self.root / "shipyard-cmake"
        stub.write_text("""#!/bin/sh
set -eu
[ "$1" = --install ] && [ "$3" = --prefix ] && [ "$4" = /clang22-cross ] || exit 2
[ "$DESTDIR" = "$(dirname "$0")" ] || exit 3
mkdir -p "$DESTDIR$4/bin" "$DESTDIR$4/lib" "$DESTDIR$4/include"
""")
        stub.chmod(0o755)
        return cache

    def test_stale_cxx_compiler(self):
        cache = self.prepare_install()
        cache.write_text(cache.read_text().replace("STRING=x86_64", "STRING=arm64")
                         .replace("bin/clang++", "bin/old-clang++"))
        self.assertIn("CMAKE_CXX_COMPILER=", self.run_install().stderr)

    def test_stale_linux_cxx_target(self):
        cache = self.prepare_install(host="linux")
        cache.write_text(cache.read_text().replace(f"CXX_COMPILER_TARGET:STRING={TRIPLE}",
                                                   "CXX_COMPILER_TARGET:STRING=arm64-apple-macos11"))
        self.assertIn("CMAKE_CXX_COMPILER_TARGET=", self.run_install("linux").stderr)

    def test_darwin_alias_to_linux_tool(self):
        alias = self.llvm / "bin/llvm-lipo"
        alias.unlink()
        alias.symlink_to(f"../{TRIPLE}/bin/llvm-lipo")
        self.assertIn("llvm-lipo", self.stage("arm64", False))

    def test_missing_backend(self):
        cache = self.prepare_install("X86")
        cache.write_text(cache.read_text().replace("STRING=x86_64", "STRING=arm64"))
        result = self.run_install()
        self.assertIn("AArch64", result.stderr)
        self.assertNotEqual(result.returncode, 0)

    def test_install_preflight_and_destination(self):
        cache = self.prepare_install()
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CMAKE_OSX_ARCHITECTURES", result.stderr)
        self.assertFalse((self.root / "clang22-cross").exists())
        cache.write_text(cache.read_text().replace("STRING=x86_64", "STRING=arm64"))
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.root / "clang22-cross/bin/llvm-lipo").is_symlink())

    def test_linux_relocation_and_repeat(self):
        self.stage("linux")
        self.stage("linux")
        moved = self.root / "moved"
        moved.mkdir()
        for name in ("clang22", "llvm22", "libcxx22"):
            (self.root / name).rename(moved / name)
        for src, dst in (("bin/lipo", "bin/llvm-lipo"), ("bin/strip", "bin/llvm-strip"),
                         ("bin/FileCheck", "bin/FileCheck"), ("lib/libLTO.so", "lib/libLTO.so"),
                         ("include/llvm-c/lto.h", "include/llvm-c/lto.h")):
            self.assertTrue((moved / "clang22" / src).samefile(moved / "llvm22" / TRIPLE / dst))

        for name in ("libc++.so.1", "libc++abi.so.1"):
            self.assertTrue((moved / "clang22/lib" / name).samefile(
                moved / "libcxx22/lib" / TRIPLE / name))
        self.assertTrue((moved / "clang22/lib/libLLVM.so.22.1").samefile(
            moved / "llvm22" / TRIPLE / "lib/libLLVM.so.22.1"))

    def test_wrong_host_alias(self):
        tool = self.llvm / TRIPLE / "bin/llvm-lipo"
        tool.unlink()
        tool.symlink_to("../../bin/llvm-lipo")
        self.assertIn("llvm-lipo", self.stage("linux", False))

    def test_target_dylib_shadowing(self):
        (self.root / "clang22/lib/libc++.1.dylib").touch()
        result = subprocess.run(["sh", ROOT / "tests/shared-host-test.sh",
                                 "x86_64", self.root], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("shadows libcxx22", result.stderr)

    def test_missing_generator(self):
        result = subprocess.run(["sh", ROOT / "tests/shared-host-test.sh",
                                 "linux", self.root], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing host generator", result.stderr)

    def test_missing_runtime(self):
        (self.root / "libcxx22/lib/libc++.1.dylib").unlink()
        self.assertIn("libc++.1.dylib", self.stage("arm64", False))

    def test_darwin_prefixes(self):
        for arch, name in (("arm64", "clang22-cross"), ("x86_64", "clang22")):
            self.stage(arch)
            for path in ("bin/llvm-otool", "lib/libLTO.dylib"):
                self.assertTrue((self.root / name / path).samefile(self.llvm / path))

    def test_refuse_collision_before_writing(self):
        existing = self.root / "clang22/bin/llvm-strip"
        existing.write_text("keep")
        self.assertIn("llvm-strip", self.stage("linux", False))
        self.assertEqual(existing.read_text(), "keep")
        self.assertFalse((self.root / "clang22/bin/FileCheck").is_symlink())

    def test_missing_linux_tool_cannot_fall_back_to_darwin(self):
        (self.llvm / TRIPLE / "bin/llvm-lipo").unlink()
        self.assertIn("llvm-lipo", self.stage("linux", False))

    def test_wrong_pin(self):
        (self.llvm / "mavergreen.plist").write_bytes(plistlib.dumps(
            dict(product="llvm22", version=f"{UPSTREAM}-mavericks.0")))
        self.assertIn((ROOT / "components/llvm22/version").read_text().strip(), self.stage("x86_64", False))


if __name__ == "__main__":
    unittest.main()
