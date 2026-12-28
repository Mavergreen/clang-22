#!/usr/bin/env python3
# platform: host-agnostic
"""Package preverified sibling stages. A release uses its own libcxx22 build."""
import os
from pathlib import Path
import plistlib
import re
import sys

TRIPLE = 'x86_64-unknown-linux-gnu'
UPSTREAM = (Path(__file__).resolve().parents[1] / 'UPSTREAM_VERSION').read_text().strip()


def revision(tag):
    if not isinstance(tag, str) or not re.fullmatch(re.escape(UPSTREAM) + r'-mavericks\.[0-9]+', tag):
        raise ValueError(f'expected a pinned {UPSTREAM} release, got {tag!r}')
    return int(tag.rsplit('.', 1)[1])


def manifest(prefix, product, version):
    path = prefix / 'mavergreen.plist'
    if path.is_symlink() or not path.is_file():
        raise ValueError(f'missing regular manifest at {path}')
    data = plistlib.loads(path.read_bytes())
    if data.get('product') != product or data.get('version') != version:
        raise ValueError(f'expected {product} {version} at {prefix}')
    return data


class Siblings:
    def __init__(self, version):
        self.root = Path(os.environ['CLANG22_SPLIT_ROOT']).resolve(strict=True)
        self.pins = (self.root / 'siblings').read_text().splitlines()
        if len(self.pins) != 1:
            raise ValueError('expected one siblings line')
        compiler, self.llvm, runtime = self.pins[0].split()
        revision(self.llvm)
        if compiler != version or runtime != version:
            raise ValueError(f'compiler and runtime must both be {version}')
        self.version = version
        data = manifest(self.root / 'llvm22', 'llvm22', self.llvm)
        manifest(self.root / 'libcxx22', 'libcxx22', runtime)
        floors = [s.split('>=', 1)[1] for s in data.get('requires', []) if s.startswith('libcxx22>=')]
        if len(floors) != 1 or revision(runtime) < revision(floors[0]):
            raise ValueError(f'llvm22 {self.llvm} requires a compatible libcxx22 floor, got {floors}')
        self.requires = ['sdk10-9', 'libcxx22>=' + runtime, 'llvm22>=' + self.llvm]

    def write_pins(self, dist):
        text = f'{self.version} {self.llvm} {self.version}\n'
        path = dist / 'siblings'
        if path.is_symlink() or (path.exists() and path.read_text() != text):
            raise ValueError(f'conflicting pins at {path}')
        if not path.exists():
            path.write_text(text)

    def links(self, prefix, linux):
        llvm = self.root / 'llvm22'
        runtime = self.root / 'libcxx22/lib'
        if linux:
            llvm /= TRIPLE
            runtime /= TRIPLE
        libs = [llvm / 'lib' / ('libLLVM.so' if linux else 'libLLVM.dylib')]
        libs += [runtime / (lib + ('.so.1' if linux else '.1.dylib')) for lib in ('libc++', 'libc++abi')]
        for lib in libs:
            if not lib.is_file() or not lib.stat().st_size:
                raise ValueError(f'missing runtime library {lib}')
        links = {}
        for folder in ('bin', 'lib', 'include'):
            parent = prefix / folder
            if parent.is_symlink():
                raise ValueError(f'unexpected symlink {parent}')
            for entry in parent.glob('*'):
                if not entry.is_symlink():
                    continue
                rel = entry.relative_to(prefix).as_posix()
                owner = llvm
                if folder == 'bin':
                    name = 'llvm-' + entry.name if entry.name in ('lipo', 'strip') else entry.name
                    source = llvm / 'bin' / name
                elif rel in ('include/llvm', 'include/llvm-c', 'lib/libLTO.so' if linux else 'lib/libLTO.dylib'):
                    source = llvm / rel
                elif linux and rel == 'lib/libLLVM.so.22.1':
                    source = llvm / rel
                elif linux and rel in ('lib/libc++.so.1', 'lib/libc++abi.so.1'):
                    owner = runtime
                    source = runtime / entry.name
                else:
                    continue
                target = '../../' + source.relative_to(self.root).as_posix()
                if os.readlink(entry) != target:
                    continue
                if not source.resolve(strict=True).is_relative_to(owner.resolve(strict=True)):
                    raise ValueError(f'wrong host or owner for {source}')
                if folder == 'bin' and not (source.is_file() and os.access(source, os.X_OK)):
                    raise ValueError(f'unusable tool {source}')
                links[rel] = target
        for tool in ('llvm-nm', 'llvm-lipo', 'llvm-otool', 'llvm-strings'):
            if 'bin/' + tool not in links:
                raise ValueError(f'missing forwarder for {tool}')
        return links


if __name__ == '__main__':
    try:
        print(Siblings(sys.argv[1]).llvm)
    except (ValueError, OSError, plistlib.InvalidFileException) as err:
        sys.exit(f'shared-package: {err}')
