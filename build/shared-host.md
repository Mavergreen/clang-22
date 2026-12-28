# Standalone Clang and lld host build

The Linux x86_64 builder stages Clang and lld against an installed LLVM. The source
tree still provides the front end, linker and target runtimes. Host builds use the
previous compiler and libcxx22. Packages use this release's runtime.

1. Run `SOURCE="$(sh build/fetch-llvm-source.sh "$WORK")"`. This verifies the source
   signature and applies the split patch set. Set `BOOTSTRAP` to the verified Linux
   clang22 prefix with its SDK configured and `BUILD` to a fresh build directory.
   Put shipyard-cmake on PATH and set SHIPYARD_SCRIPTS to the installed scripts.
2. Use `sh build/split-inputs.sh "$STAGES/$host"` for each host. The release tarballs
   include Darwin libraries and the Linux generators. Keep all paths absolute and free
   of whitespace and leave DESTDIR unset. For an isolated Darwin job run the
   `generator linux` action before the host build to build just clang-tblgen.
3. Build Linux first to supply clang-tblgen for the Darwin builds. Run each build through shipyard's job scheduler where available. Set SHIPYARD to its checkout and JOBS and MINUTES to the resources for each job.

```sh
for host in linux x86_64 arm64; do
  "$SHIPYARD/.superpowers/tools/big-job" --cpus "$JOBS" --minutes "$MINUTES" \
    --name "clang: standalone $host" -- bash build/build-shared-host.sh \
    build "$host" "$SOURCE" "$BUILD" "$BOOTSTRAP" "$STAGES/$host" "$JOBS" || exit 1
done
```

The `configure` action stops after generating the two Ninja trees. The `install` action reuses completed trees. Use a fresh destination without an existing clang22 or clang22-cross prefix. For a reinstall, supply the same verified inputs and source paths. Keep the dependencies together with the host prefix when relocating it.

4. Run `python3 tests/shared-llvm-test.py` for the fixture tests. On each corresponding host run `sh tests/shared-host-test.sh "$host" "$STAGES/$host"` with CMake, Ninja and a working native C compiler. Set HOST_CC to select that compiler. The test checks the config-free target, tools, libLTO loading, CMake imports and a libclang client. After SDK setup, also run `tests/libclang-test.sh` with TC set to the host prefix.

The arm64 product is clang22-cross. The other two are clang22. Consumers using CMake should pass LLVM_DIR from the sibling llvm22/lib/cmake/llvm on Darwin or llvm22/x86_64-unknown-linux-gnu/lib/cmake/llvm on Linux, together with Clang_DIR and LLD_DIR from the host product.

## Development archives during migration

For a separate LLVM prefix, call `sh build/package-llvm-dev.sh STAGE PLATFORM OUT LLVM_PREFIX`. Use the Darwin llvm22 prefix for darwin-x86_64 and darwin-arm64, and its x86_64-unknown-linux-gnu subdirectory for linux-x86_64. Set LLVM_LIPO to the builder's native llvm-lipo for Darwin output. The sibling libcxx22 supplies the runtime for llvm-config. The arm64 development archive also needs the Mavericks target libc++.a and matching C++ headers in STAGE. Keep the old three-argument call for monolithic inputs.

## Release gates

- Verify the signed source, release checksums and licenses for every input. Check baseline Linux ABI and manifests in the locked container. Exercise Zig on each supported host before retiring llvm22-dev.
- Keep target libc++.a and compiler-rt separate from the host dynamic libraries. On Mavericks, `DYLD_PRINT_LIBRARIES=1 clang --version` in a trial with the target dylib in clang22/lib loaded clang22/bin/../lib/libc++.1.dylib. The host must use the sibling libcxx22. Do not overlay the full dynamic target stage.
- Validate Apple Silicon execution, self-build, plugins, exception and weak binding tests, stock Mavericks startup and complete download sizes. The experimental LLVM relink requires an ABI decision.
- Before publishing, break the bootstrap release cycle in llvm-22, teach shipyard to fetch verified siblings, and exercise standalone extraction, upgrades from .52, interrupted installs and rollback with the real updater.

## Rehearsing split release packages

Keep publication on hold until the signed upgrade and compatibility checks pass.
The packaging commands accept an optional `CLANG22_SPLIT_ROOT` for a private rehearsal.

1. Stage the exact verified `llvm22` and candidate `libcxx22` product trees under that directory, including
   their manifests. Check the artifact hashes and architectures before staging. Use the Linux host
   archives for Linux and the Darwin products for each Mac. Use the normal installed product layout,
   without a second bundled runtime inside LLVM.
2. Write one line in `$CLANG22_SPLIT_ROOT/siblings` with the candidate clang version, tested LLVM
   version and candidate runtime version, separated by spaces. The first and last must match the
   compiler release. All three need the same LLVM upstream. Keep the version file and both Mac
   package roots private to this build. Use a fresh work directory for each run.
3. Assemble the compiler with the matching forwarders, configs, target runtimes and notices.
   Export `CLANG22_SPLIT_ROOT` for both manifest generation and packaging. Use
   `build/package-native-pkg.sh` and `build/package-cross-pkg.sh` for Darwin. Use
   `build/render-linux-manifest.sh PREFIX` then `build/package-linux.sh PREFIX DIST` on Linux.
   The distribution directory gets a `siblings` file for Shipyard's split fetcher. Supply the
   same pin set to every host build. Verify the outputs agree before collecting them.
4. On Darwin, extract the standalone archive and run its top-level `bin/setup-sdk` with the local
   10.9 SDK. Keep the compiler, llvm22 and libcxx22 directories together. The package contains
   the compiler only and requires the installed SDK, libcxx22 and llvm22. Linux's product archive
   uses Shipyard's split extraction mode. Version-only consumers need Shipyard with release sibling discovery.

### Upgrade boundary

Run `python3 tests/shared-package-test.py` and `sh tests/shared-upgrade-test.sh` with
`SHIPYARD_SCRIPTS` set. In the latter fixture, Shipyard's `install-products.sh --dry-run` kept
the SDK and ordered libcxx22, llvm22, then clang22. It kept newer installed siblings. The generated
preinstall refused missing dependencies and an incomplete LLVM library before removing the old
compiler. After a successful preinstall, the old prefix was absent. The test restored its own
backup and retried the payload extraction.

The resolver and installer-script checks do not establish Sparkle upgrade behavior. **UNVERIFIED**
on the signed .52 update path are automatic provisioning of missing products, interruption recovery,
preservation of the old compiler throughout installation, and automatic rollback. A direct package
with only the SDK installed fails preflight. Require a transition that supplies the prerequisites
and demonstrates recovery in a disposable guest before changing either feed. Verify public archive
equivalence for the nested layout, the production Linux release and the real Apple Silicon build too.

### Mavericks recovery rehearsal

In GitHub Actions run 52315385168, `gh api repos/Mavergreen/clang-22/actions/jobs/161829494048/logs`
reported an installer failure with LLVM withheld and then
`PASS: restored the previous compiler from its package`. The guest checked the old
compiler digest and command link, moved the old compiler and updater aside after
unlinking, reinstalled .52 from the verified package, and installed the split
candidate. This used the .52 version for both packages on the PR. The publishing
run tests the incremented version. Interactive Sparkle installation and automatic
rollback remain **UNVERIFIED**.

### Linux installation rehearsal

On pet, a private file release paired the clean split host build with llvm22 .5 and libcxx22
.52. The compiler carried a trial .52 identity for this rehearsal. The root already contained
the Mavericks SDK. With Shipyard f969c762's installer logic, running
`sh scripts/install-products.sh --root "$ROOT" clang22@22.1.8-mavericks.52` twice installed
the dependencies in order and kept them on the second pass. With `bin` set to the installed
clang22/bin, `"$bin/clang" --no-default-config -print-target-triple` printed
`x86_64-apple-macos10.9` on both passes. Compiling a C main and running
`"$bin/llvm-nm" clean` and `"$bin/llvm-nm" warm` showed `0000000100000740 T _main`.
`HOST_CC=/usr/bin/cc sh tests/shared-host-test.sh linux "$ROOT/usr/local/mavergreen"`
passed the tool and libLTO probes and reported `PASS: clang version 22.1.8` from the client.
This used a disposable prefix without sudo. Privileged installation remains UNVERIFIED.

### Qualify Linux builds on glibc 2.35

Run the Linux build in the locked image from `build/linux/Dockerfile`. For a private
rehearsal, prepare a disposable repository copy with Shipyard's `stage-apt-debs.sh`
as in the Linux release job. Use that image for the build and for execution after
installation. Keep the verified sources, compiler, Shipyard and both dependencies
read-only. The build and staging directories need to be writable.

Inside the image, mount the repository at `/trial`, patched source at `/src`,
bootstrap at `/bootstrap`, Shipyard at `/prefix/shipyard` and fresh work at `/job`.
Mount the products at `/job/root/llvm22` and `/job/root/libcxx22`. With the image
run scheduled through big-job, run these commands inside it.

```sh
set -eu
cmp /tmp/actual.lock /trial/build/linux/packages.lock
getconf GNU_LIBC_VERSION
export PATH=/prefix/shipyard/bin:$PATH
bash /trial/build/build-shared-host.sh build linux /src /job/obj /bootstrap /job/root 8
sh /trial/build/verify-linux-host.sh --siblings /job/root
```

Use the same CPU count for the scheduler and the build. After composing the target
files, packaging and installing, mount the installed product parent read-only at
`/relocated` and repeat the audit there. Run `tests/shared-host-test.sh linux /relocated`
with `HOST_CC` pointing to a native C compiler. The single-prefix audit remains the
gate for monolithic packages. The sibling audit checks all three host trees and
their relative library paths, including the forwarded SONAMEs. It allows the system
`libgcc_s.so.1` used by the trial. Confirm that dependency is acceptable for supported
Linux hosts before enabling release builds.

On pet, `readelf -Ws libclang-cpp.so.22.1` on the initial host build showed
`__isoc23_strtol@GLIBC_2.38` and `__isoc23_strtoul@GLIBC_2.38`. That build's
`clang --version` failed in the locked container with `GLIBC_2.38` missing.
The commands above with the cached clang22-linux-build image passed the lock
comparison, printed `glibc 2.35` and reported
`PASS: 104 sibling x86_64 ELF files, glibc <=2.35` on the fresh build.

The same audit passed all 104 files again after two private `install-products.sh`
runs and relocation. This rehearsal used the previous trial's target files, SDK and
.52 identity. In the image, the native C wrapper invoked the installed clang with
`--no-default-config --target=x86_64-unknown-linux-gnu -fuse-ld=lld -rtlib=libgcc`.
The host test reported that all required tools execute, libLTO matches its header and
the client prints `clang version 22.1.8`. The compile-only step warned about the
wrapper's two unused link flags. A native C main exited zero. The default clang
and clang++ linked C and C++ Mach-O programs. `llvm-otool -l apple` reported
`LC_VERSION_MIN_MACOSX` version 10.9 and SDK 10.9 for the C program.
