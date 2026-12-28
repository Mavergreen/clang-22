#!/usr/bin/env python3
# platform: host-agnostic
"""Exercise release packagers on disposable, preverified sibling fixtures."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import shutil
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
UPSTREAM = (ROOT / 'UPSTREAM_VERSION').read_text().strip()
V = UPSTREAM + '-mavericks.53'
LLVM = UPSTREAM + '-mavericks.5'
TRIPLE = 'x86_64-unknown-linux-gnu'


class Packages(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / 'dist'
        self.out.mkdir()
        self.env = dict(os.environ, CLANG22_SPLIT_ROOT=str(self.root),
                        SOURCE_DATE_EPOCH='1700000000', REPO_ROOT=str(ROOT))
        self.env.setdefault('SHIPYARD_SCRIPTS', str(ROOT.parent / 'mavergreen-shipyard/scripts'))
        (self.root / 'siblings').write_text(f'{V} {LLVM} {V}\n')
        for name, version in [('llvm22', LLVM), ('libcxx22', V)]:
            d = self.root / name
            d.mkdir()
            data = dict(product=name, version=version)
            if name == 'llvm22':
                data['requires'] = ['libcxx22>=' + UPSTREAM + '-mavericks.52']
            (d / 'mavergreen.plist').write_bytes(plistlib.dumps(data))

    def make(self, host='linux'):
        self.product = 'clang22-cross' if host == 'arm64' else 'clang22'
        self.prefix = self.root / self.product
        linux = host == 'linux'
        sub = TRIPLE if linux else ''
        self.llvm = self.root / 'llvm22' / sub
        self.runtime = self.root / 'libcxx22/lib' / sub
        for directory in [self.prefix / 'bin', self.prefix / 'lib', self.prefix / 'share/clang22',
                          self.llvm / 'bin', self.llvm / 'lib', self.runtime]:
            directory.mkdir(parents=True, exist_ok=True)
        for tool in ['clang', 'clang++', 'ld64.lld', 'llvm-lipo', 'llvm-nm', 'llvm-otool', 'llvm-strings']:
            dest = self.prefix / 'bin' / tool
            if tool.startswith('llvm-'):
                path = self.llvm / 'bin' / tool
                dest.symlink_to(os.path.relpath(path, dest.parent))
                dest = path
            dest.write_text('#!/bin/sh\necho ok\n')
            dest.chmod(0o755)
        (self.llvm / 'lib' / ('libLLVM.so' if linux else 'libLLVM.dylib')).write_bytes(b'llvm')
        for lib in ['libc++', 'libc++abi']:
            (self.runtime / (lib + ('.so.1' if linux else '.1.dylib'))).write_bytes(b'cxx')
        (self.prefix / 'share/clang22/identity.json').write_text(json.dumps({'version': V}))
        (self.prefix / 'SDKs').symlink_to('/not-shipped')

    def command(self, script, *args, ok=True):
        p = subprocess.run(['sh', str(BUILD / script), *args], env=self.env,
                           capture_output=True, text=True)
        self.assertEqual(p.returncode == 0, ok, p.stdout + p.stderr)
        return p

    def linux(self, ok=True):
        self.command('render-linux-manifest.sh', self.prefix)
        return self.command('package-linux.sh', self.prefix, self.out, ok=ok)

    def test_linux(self):
        self.make()
        self.linux()
        with tarfile.open(next(self.out.glob('*.tar.gz'))) as tgz:
            base = 'opt/mavergreen/clang22'
            self.assertEqual(tgz.getmember(base + '/bin/llvm-nm').linkname,
                             '../../llvm22/' + TRIPLE + '/bin/llvm-nm')
            self.assertFalse(any('/SDKs' in s or '/mavergreen/llvm22/' in s for s in tgz.getnames()))
            data = plistlib.loads(tgz.extractfile(base + '/mavergreen.plist').read())
            self.assertEqual(data['requires'], ['sdk10-9', 'libcxx22>=' + V, 'llvm22>=' + LLVM])
        self.assertEqual((self.out / 'siblings').read_text(), (self.root / 'siblings').read_text())

    def darwin(self, arch):
        self.make(arch)
        for name in ('strip', 'lipo'):
            dest = self.llvm / 'bin' / ('llvm-' + name)
            if not dest.exists():
                shutil.copy2(self.llvm / 'bin/llvm-nm', dest)
                (self.prefix / 'bin' / dest.name).symlink_to('../../llvm22/bin/' + dest.name)
            (self.prefix / 'bin' / name).symlink_to('../../llvm22/bin/' + dest.name)
        self.command('darwin-driver-links.sh', self.prefix, 'shared')
        stage = self.root / 'stage'
        inside = Path('usr/local/mavergreen') / self.product
        (stage / inside).parent.mkdir(parents=True)
        self.prefix.rename(stage / inside)
        pkg = self.root / 'pkg'
        self.command('archive-then-pkg-root.sh', stage, self.product, V, arch, self.out, pkg)
        compiler = pkg / inside
        for name in ('strip', 'lipo'):
            self.assertEqual(os.readlink(compiler / 'bin' / name), '../../llvm22/bin/llvm-' + name)
        self.assertEqual(os.readlink(compiler / 'SDKs'), '../sdk10-9/SDKs')
        self.assertFalse((compiler.parent / 'llvm22').exists())
        self.assertFalse((compiler.parent / 'libcxx22').exists())
        self.assertEqual(os.readlink(compiler / 'bin/llvm-nm'), '../../llvm22/bin/llvm-nm')
        self.assertEqual((self.out / 'siblings').read_text(), (self.root / 'siblings').read_text())
        shutil.rmtree(self.llvm)
        shutil.rmtree(self.runtime.parent)
        moved = self.root / 'moved'
        moved.mkdir()
        subprocess.run(['tar', '-xzf', next(self.out.glob('*.tar.gz')), '-C', moved], check=True)
        top = moved / f'{self.product}-{V}'
        self.assertEqual(subprocess.check_output([top / 'bin/llvm-nm'], text=True), 'ok\n')
        self.assertEqual((top / 'bin/llvm-nm').resolve(), top.resolve() / 'llvm22/bin/llvm-nm')
        self.assertEqual(len(list(top.rglob('libc++.1.dylib'))), 1)
        self.assertEqual(len(list(top.rglob('libLLVM.dylib'))), 1)
        self.assertFalse(list(top.rglob('mavergreen.plist')))
        self.assertFalse(list(top.rglob('SDKs')))
        sdk = moved / 'MacOSX10.9.sdk'
        (sdk / 'usr/lib').mkdir(parents=True)
        (sdk / 'usr/lib/libSystem.dylib').touch()
        (sdk / 'SDKSettings.plist').write_bytes(plistlib.dumps({'Version': '10.9'}))
        subprocess.run([top / 'bin/setup-sdk', sdk], check=True, stdout=subprocess.PIPE)
        self.assertEqual((top / self.product / 'SDKs' / sdk.name).resolve(), sdk.resolve())

    def test_wrapper_only_link(self):
        self.make('x86_64')
        (self.prefix / 'bin/cc').symlink_to('../../bin/clang')
        stage = self.root / 'stage'
        inside = stage / 'usr/local/mavergreen/clang22'
        inside.parent.mkdir(parents=True)
        self.prefix.rename(inside)
        self.command('archive-then-pkg-root.sh', stage, self.product, V, 'x86_64',
                     self.out, self.root / 'pkg', ok=False)
        self.assertFalse(list(self.out.glob('*.tar.gz')))

    def test_missing_driver(self):
        self.make()
        (self.prefix / 'bin/clang').unlink()
        self.linux(ok=False)

    def test_wrong_runtime_owner(self):
        self.make()
        lib = self.runtime / 'libc++.so.1'
        lib.unlink()
        lib.symlink_to('../../../siblings')
        self.linux(ok=False)

    def test_native(self):
        self.darwin('x86_64')

    def test_cross(self):
        self.darwin('arm64')

    def test_bad_floor(self):
        self.make()
        p = self.root / 'llvm22/mavergreen.plist'
        data = plistlib.loads(p.read_bytes())
        data['requires'] = ['libcxx22>=' + UPSTREAM + '-mavericks.54']
        p.write_bytes(plistlib.dumps(data))
        self.command('render-linux-manifest.sh', self.prefix, ok=False)

    def test_stale_pin(self):
        self.make()
        (self.root / 'siblings').write_text(f'{LLVM} {LLVM} {V}\n')
        self.command('render-linux-manifest.sh', self.prefix, ok=False)

    def test_wrong_host(self):
        self.make()
        target = self.llvm / 'bin/llvm-nm'
        other = self.root / 'llvm22/bin/llvm-nm'
        other.parent.mkdir()
        target.rename(other)
        target.symlink_to('../../bin/llvm-nm')
        self.linux(ok=False)
        self.assertFalse(list(self.out.glob('*.tar.gz')))

    def test_escape(self):
        self.make()
        (self.prefix / 'lib/leak').symlink_to('../../siblings')
        self.linux(ok=False)


if __name__ == '__main__':
    unittest.main()
