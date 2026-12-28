#!/usr/bin/env python3
# platform: host-agnostic
"""Fail closed on ELF requirements beyond the declared Linux host baseline."""
from pathlib import Path
import os
import re
import subprocess
import sys


TRIPLE = 'x86_64-unknown-linux-gnu'
SYSTEM = {'libc.so.6', 'libm.so.6', 'libpthread.so.0', 'libdl.so.2',
          'librt.so.1', 'ld-linux-x86-64.so.2'}


def elf(path):
    with path.open('rb') as stream:
        return stream.read(4) == b'\x7fELF'


def split_libraries(root):
    clang = root / 'clang22/lib'
    llvm = root / 'llvm22' / TRIPLE / 'lib'
    cxx = root / 'libcxx22/lib' / TRIPLE
    providers = {'libLLVM.so.22.1': llvm, 'libLTO.so': llvm, 'libclang-cpp.so.22.1': clang,
                 'libc++.so.1': cxx, 'libc++abi.so.1': cxx}
    for name, directory in providers.items():
        path = directory / name
        if (not path.is_file() or directory.resolve() != directory or
                path.resolve().parent != directory or not elf(path)):
            raise ValueError(f'missing or invalid ELF provider {path}')
        # libLTO may be loaded through clang22/lib. Its SONAME links belong there too.
        if directory != clang:
            link = clang / name
            if not link.is_symlink() or os.readlink(link) != os.path.relpath(path, clang):
                raise ValueError(f'missing or wrong library forwarder {link}')
    for directory in set(providers.values()):
        for name in SYSTEM | {'libgcc_s.so.1'}:
            if (directory / name).exists():
                raise ValueError(f'shadowed system dependency {directory / name}')
    return providers


def check_split(path, needed, paths, providers):
    # Resolve only product-relative paths. Never search the build machine's libraries.
    search = []
    for entry in paths:
        if entry != '$ORIGIN' and not entry.startswith('$ORIGIN/'):
            raise ValueError(f'{path}: non-relocatable runtime path {entry}')
        directory = Path(str(path.parent) + entry[len('$ORIGIN'):]).resolve(strict=True)
        if directory not in providers.values():
            raise ValueError(f'{path}: unexpected runtime directory {entry}')
        search.append(directory)
    for name in needed:
        if name not in providers:
            raise ValueError(f'{path}: unsupported host dependency {name}')
        candidate = next((d / name for d in search if (d / name).exists()), None)
        if not candidate or candidate.resolve() != (providers[name] / name).resolve():
            raise ValueError(f'{path}: missing or shadowed dependency {name}')


def inspect(prefix, providers=None):
    count = 0
    for path in sorted(prefix.rglob('*')):
        if path.is_symlink() or not path.is_file():
            continue
        if not elf(path):
            continue
        count += 1
        text = subprocess.check_output(['readelf', '-W', '-h', '-l', '-d', '-V', str(path)],
                                       text=True, env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'})
        if not re.search(r'Class:\s+ELF64', text) or not re.search(r'Machine:\s+Advanced Micro Devices X86-64', text):
            raise ValueError(f'{path}: not x86_64 ELF64')
        interpreters = re.findall(r'Requesting program interpreter: ([^]]+)\]', text)
        if any(loader != '/lib64/ld-linux-x86-64.so.2' for loader in interpreters):
            raise ValueError(f'{path}: unsupported ELF interpreter {interpreters}')
        for version in re.findall(r'\bGLIBC_(\d+(?:\.\d+)+)', text):
            if tuple(map(int, version.split('.'))) > (2, 35):
                raise ValueError(f'{path}: requires GLIBC_{version}, floor is 2.35')
        if 'GLIBC_PRIVATE' in text or re.search(r'\b(?:GLIBCXX|CXXABI)_', text):
            raise ValueError(f'{path}: private libc or external C++ runtime dependency')
        needed = set(re.findall(r'\(NEEDED\).*?\[([^]]+)\]', text)) - SYSTEM
        paths = [entry for group in re.findall(r'\((?:RPATH|RUNPATH)\).*?\[([^]]*)\]', text)
                 for entry in group.split(':')]
        if providers:
            check_split(path, needed - {'libgcc_s.so.1'}, paths, providers)
        elif needed:
            raise ValueError(f'{path}: unsupported host dependency {sorted(needed)[0]}')
        elif any(p not in ('$ORIGIN', '$ORIGIN/../lib') for p in paths):
            raise ValueError(f'{path}: non-relocatable runtime path {paths}')
    if not count:
        raise ValueError('no ELF files measured')
    return count


def verify_split(root):
    providers = split_libraries(root)
    driver = root / 'clang22/bin/clang'
    if (not driver.is_file() or driver.resolve().parent != driver.parent or
            not os.access(driver, os.X_OK) or not elf(driver)):
        raise ValueError('missing or invalid clang driver')
    return sum(inspect(prefix, providers) for prefix in
               (root / 'clang22', root / 'llvm22' / TRIPLE, root / 'libcxx22/lib' / TRIPLE))


if __name__ == '__main__':
    try:
        if len(sys.argv) == 3 and sys.argv[1] == '--siblings':
            count = verify_split(Path(sys.argv[2]).resolve(strict=True))
            print(f'PASS: {count} sibling x86_64 ELF files, glibc <=2.35')
        elif len(sys.argv) == 2:
            count = inspect(Path(sys.argv[1]))
            print(f'PASS: {count} x86_64 ELF files, glibc <=2.35, system dependencies only')
        else:
            sys.exit('usage: verify-host.py PREFIX | --siblings ROOT')
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f'verify-linux-host: {error}')
