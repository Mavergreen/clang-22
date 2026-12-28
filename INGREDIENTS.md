# Build ingredients

Everything baked into the shipped `.pkg`s (clang22, clang22-cross and libcxx22), where it is
pinned, and how a change to it reaches a release. An *ingredient* is an input to the product; the
*own upstream* is the thing this repo exists to port. An own-upstream bump cuts
`<upstream>-mavericks.1`; an ingredient bump cuts a `-mavericks.(N+1)` repackage of the same
upstream. The push that brings either publishes it: shipyard's `release-decision.sh` compares the
"Declared state" below, and this repo's own code, with what the latest release carries.

| Ingredient | Pinned in | Renovate | On a bump |
|---|---|---|---|
| LLVM/Clang source (own upstream) | `UPSTREAM_VERSION` (repo root) | ✅ customManager → `github-tags` on `llvm/llvm-project`, capped to this repo's line | `release.yml` on push to main cuts `-mavericks.1` |
| llvm22 (host tools, libraries and development headers) | `components/llvm22/version` | ✅ github-releases on Mavergreen/llvm-22 | declared state → repackage |
| Recaulk (prebuilt librecaulk.a + headers) | `components/recaulk/version` | ✅ shipyard preset manager → github-releases on Mavergreen/recaulk | declared state → the push publishes `-mavericks.(N+1)` |
| LLVM release-signing keys | `keys/llvm-release.asc` | ❌ **untrackable — manual refresh** (see below) | not a watched path; a stale bundle fails the build loudly, never silently |
| MacOSX10.9 and MacOSX11.3 SDKs | `Mavergreen/shipyard@v1` (`fetch_sdk.sh` selects 10.9 for x86_64 and 11.3 for arm64) | ✅ github-actions manager tracks the tag | `@v1` is a *moving* tag, so content moves without any path here changing |
| Sparkle framework (embedded in the updater `.app`) | `Mavergreen/shipyard@v1` (`mavericks_fetch_sparkle`; Sparkle 1.x — the last line that runs on 10.9) | ✅ via `@v1` (github-actions manager) | content moves with `@v1` |
| Linux clang22 bootstrap (Darwin package builds only) | `build/ci-darwin-bootstrap.sh` pins the .37 release and SHA-256 | ❌ untrackable by the current managers (version and digest move together) | verified seed update and deliberate repackage |
| Longboat (CI only: the two Darwin install jobs use `longboat sdk install 10.9` to satisfy the packages' sdk10-9 requirement) | `components/longboat/version` | ✅ `github-releases` on `Mavergreen/longboat`, `YYYYMMDD.N` versioning | no release: nothing shipped changes |
| Sparkle EdDSA public key | `updater/ed25519_key.pub` | ❌ untrackable (our own key) | baked into the updater's `Info.plist` as `SUPublicEDKey`; paired with the `SPARKLE_PRIVATE_KEY` secret |

Not ingredients: `build/*.sh`, `native-bootstrap/` and `components/clang22/` (the hand-moved
compiler the Linux llvm22-dev build uses) are this repo's own recipe: a change there since the last
release is released by the push that brings it, as the next `-mavericks.N`.

Patches (`patches/*.patch`, applied to the GPG-verified source by shipyard's `apply_patches.sh`,
which `build/build-cross.sh`, `build/build-native.sh` and `build/build-linux.sh` all call: CI's native
job unpacks its own copy of the tarball): upstream LLVM fixes the pinned version lacks, each rebased onto
it and naming its upstream commit in its header, or Mavergreen's own fix where upstream has none yet:
`0001-arm64e-x1-tbd.patch`, so ld64.lld reads macOS 27's SDK stubs (upstream's), and
`0002-lld-weak-bindings-by-name.patch`, so 10.9's dyld coalesces weak symbols across images (ours, to
offer upstream), and `0003-clang-catch-by-value-exn-alignment.patch`, so a caught `__int128` or
16-byte-aligned class does not fault on 10.9 to 10.13 (ours, to offer upstream), and
`0004-libcxx-make-exception-ptr-exn-alignment.patch`, so `std::make_exception_ptr` of a
16-byte-aligned class does not fault there either (ours; upstream's Apple availability annotations
already avoid it, so it's needed only because we build libc++ without them), and
`0005-clang-no-arclite-for-macos-10.8.patch`, so an ARC Objective-C program for 10.9 links without
libarclite, which 10.8 and later do not need and this toolchain does not ship (ours), and
`0006-libcxx-iostream-init-per-tu.patch`, so a global constructor can use `std::cout` although
libc++ is linked statically, after the program's objects (ours), and
`0007-clang-mavergreen-own-libcxx.patch`, so over-aligned allocation and sized delete work for
10.9 with the toolchain's own libc++ (ours), and
`0008-llvm-objcopy-macho-refuse-header-overflow.patch`, so llvm-install-name-tool refuses load
commands that outgrow the header pad, as Apple's install_name_tool does, instead of writing them over
`__text` and exiting 0 (ours), and
`0009-lld-reexport-referenced-dylib-symbols.patch`, so ld64.lld re-exports only the dylib symbols a
link references, as ld64 does, and `-dead_strip_dylibs` cannot leave export-trie entries naming no
dylib (Aqua WebKit's), and
`0010-clang-cc1as-target-sdk-version.patch`, so an assembled object records the SDK version the driver
passes, as a compiled one does, and arm64 objects assembled from `.S` meet the 11.3 SDK pin (ours), and
`0013-llvm-otool-honour-arch.patch`, so llvm-otool's `-arch` reads the slice it names, and fails when a
fat file lacks it, instead of printing the host's slice (ours), and
`0011-llvm-coro-frame-stable-alloca-sort.patch`, so a coroutine frame's layout depends on the IR alone,
not on the C++ library the compiler was built against: the Linux-hosted and Mac-hosted clang22 lay out
the same frame alike (ours, the same bytes as swift's), and
`0012-llvm-objcopy-macho-reexport-dylib.patch`, so llvm-install-name-tool edits a dylib that
re-exports, upward-links or lazy-links another, as libcxx22's `libc++.1.dylib` re-exports
`libc++abi.1.dylib`, instead of refusing it (ours). The cfgs also pass `-headerpad_max_install_names`, so what the toolchain
links can take new install names and rpaths afterwards. Recaulk splits `librecaulk.a` in two, and the cfgs
link the halves: `librecaulk-libsystem.a`, the members that override a name 10.9's libSystem exports
(`pthread_get_stacksize_np`, `sysconf`, `close`, `posix_spawn` and the rest), ahead of the program's inputs,
so a link that names `-lSystem` first, as rustc's does, still binds Recaulk's; and `librecaulk-rest.a`, every
other member, at the tail, so a program's own definitions win. No member is in both, so `-Wl,-all_load` and
`-ObjC` links work (`tests/recaulk-all-load-test.sh`). `lib/librecaulk.a` still ships whole, for a link that
names it; one that also relies on the cfgs loads its members twice under `-all_load`. They name no system library after `librecaulk.a`:
each Recaulk member (from 20261119.1) names the frameworks and libraries it needs, so a program gets
them only by using that member, and one that calls CoreFoundation, Security or the objc runtime itself
names them. The patches apply with no fuzz, so an `UPSTREAM_VERSION` bump that breaks one fails the
build by name; drop a patch once the new version carries its commit. A change here is a deliberate
repackage.

## Why no source checksum is pinned for LLVM

There is no `LLVM_SHA256` in `build/versions.sh` on purpose. A pinned hash cannot vouch for a tarball
that does not exist yet, so it is exactly the thing that blocks the bot: every LLVM bump would need a
human to fetch and paste one. Instead `build/build-cross.sh` GPG-verifies
`llvm-project-<ver>.src.tar.xz` against `keys/llvm-release.asc` — a signature vouches for bytes nobody
has seen, which is what makes a Renovate bump of `UPSTREAM_VERSION` self-contained.

## Why the LLVM signing keys are untracked

`keys/llvm-release.asc` is LLVM's published release-key bundle, fetched verbatim from
<https://releases.llvm.org/release-keys.asc> — the URL llvm/llvm-project's own release body names
under "Verifying Packages". There is no version or datasource for Renovate to compare against, so
there is nothing to track.

It carries **all six** LLVM release managers rather than only whoever signed the currently pinned
release. LLVM rotates who cuts a release (22.1.1 was Douglas Yung), so a single-key bundle would make
a routine Renovate bump fail on an unrelated-looking GPG error the day the rotation lands — defeating
the point of preferring a signature to a hash. Carrying the set LLVM publishes for this purpose is
their own trust model, not a widening of ours. Refresh the file if LLVM adds a release manager; the
failure mode is a loud build failure at `gpg --verify`, never a silent downgrade.

## libc++ takes its builtins from compiler-rt

The Darwin runtimes build sets `LIBCXX_USE_COMPILER_RT=ON`, so libc++ leaves out
`int128_builtins.cpp`, its own external `___muloti4`. The driver links compiler-rt's copy into every
program, so with libc++'s copy in, a C++ link with `-Wl,-all_load` defined it twice
(`ld64.lld: error: duplicate symbol: __muloti4`, PR #79's 10.9 guest, 2026-12-23). The build fails if
`libc++.a` defines any symbol `libclang_rt.osx.a` defines, comparing the two archives'
defined-symbol sets, so a new clash is found at build time, not at a user's link.

libcxx22's `libc++.1.dylib` no longer exports `___muloti4` (from 22.1.8-mavericks.51). Measured first,
2026-12-23: no Mach-O binds it, or any other int128 builtin, from libc++.
- The latest release of all 60 public Mavergreen repos (63 pkgs, 1947 slices) reference `___muloti4`
  nowhere, and bind no int128 builtin from libc++ (system or libcxx22).
- The release before each of those for every product that requires libcxx22 or clang22
  (antigravity-cli 20261223.1, claude-code 20261223.2, golang-126 1.26.12-mavericks.17, golang-127
  1.27.5-mavericks.17, rust 1.100.1-mavericks.18, swift 6.4.3-mavericks.1, clang-22
  22.1.8-mavericks.48), and the newer antigravity-cli 20261223.3 and rust 1.100.1-mavericks.20: 0 of
  823 Mach-O files reference `___muloti4`, and none binds an int128 builtin from libc++; the 556
  int128 references bind libSystem or stay flat in static archives (`llvm-nm -m` over every
  component's payload).
- Wowfunhappy's `libc++.1.dylib` exported `___muloti4`, but `tests/fixtures/parity/excluded.txt`
  already leaves it out of the interface libcxx22 keeps for programs built against his, as a builtin.
  UNVERIFIED: whether a program outside the family binds it from his.
For .50 alone, clang22's `libc++.a` dropped the member after libcxx22's dylib was linked from the
full archive.

## libcxx22 for arm64

libcxx22's `libc++.1.dylib` and `libc++abi.1.dylib` are fat (QUEUE 371): x86_64 at 10.9 on the 10.9 SDK,
and arm64 at 11.0 on the 11.3 SDK, at the same paths and install names, so a consumer's x86_64 and
arm64 slices link and load the same files and never pick one. The arm64 slice is LLVM's libc++ for
`arm64-apple-macos11`, built on Linux beside the arm64 compiler-rt and kept out of the toolchain, on
macOS 11's libc++abi: one C++ ABI, the system's, as on x86_64. That libc++abi lacks one name libc++
22 needs, `___cxa_init_primary_exception` (`build/cxxabi-backfills-arm64.txt`; the 11.0 and 11.3 SDKs'
`libc++abi.tbd` export the same set, measured 2026-12-25), which Recaulk back-fills for arm64 (QUEUE
378) and the arm64 `libc++abi.1.dylib` exports. It needs no Recaulk otherwise, and carries no catch
vtables: macOS 11's libc++abi catches by LLVM 22's rules. `build/build-cross.sh` holds the arm64
`libc++.a` to arm64 alone, no Recaulk reference, no compiler-rt builtin and exactly those needs, and
`tests/libcxx-shape-test.sh` checks each slice. A fat `libc++.1.dylib` loads on 10.9's dyld
(`tests/libcxx-runtime-test.sh` passed against one, 2026-12-25). UNVERIFIED: the arm64 slice on macOS
11.0 itself, where no box runs; the release's on-apple-silicon job runs it natively
(`LIBCXX_ARCH=arm64`) before anything publishes. The pkg is universal too (`--host-arch x86_64,arm64`,
its updater built for both by shipyard's `build_updater.sh`), so Apple Silicon installs and updates
it with no Rosetta; on-apple-silicon installs it before Rosetta is ensured. The standalone archive is `libcxx22-VERSION-macos-universal.tar.gz`; a consumer
bundling it in an x86_64 archive fetches it with `fetch_product_tar.sh --platform macos-universal
--thin x86_64`.

## Lines, and the two variants a line ships

A **line** is an LLVM major (this repo's root `UPSTREAM_VERSION` = 22.1.1, LINE 22). One repo ships
one LLVM major: a clang-22 user is never carried onto clang-23, because LLVM 23 arrives as a new
repo, not a bump of this one's `UPSTREAM_VERSION`. The Renovate manager uses a `depName`
(`llvm-22`) with `packageName` pointing at the real repo, capped to this line -- an uncapped line
is one Renovate bump away from silently becoming a different product.

Each line ships **two toolchain variants from one release**, plus the libcxx22 runtime. The two
variants are members of the `clang` group, so one box can hold both, and `mavergreen select clang`
picks which one owns the bare names:

| Variant | Runs on | Prefix | Identifier | Install floor |
|---|---|---|---|---|
| native | x86_64 Mavericks (the flagship) | `/usr/local/mavergreen/clang<line>` | `dev.mavergreen.clang.clang<line>` | **10.9.5** |
| cross | modern arm64 macOS | `/usr/local/mavergreen/clang<line>-cross` | `dev.mavergreen.clang.clang<line>-cross` | 11.0 |
| libcxx22 (runtime) | x86_64 Mavericks | `/usr/local/mavergreen/libcxx<line>` | `dev.mavergreen.clang.libcxx<line>` | 10.9.5 |

libcxx22 is relinked from the cross build's `libc++.a` by `build/build-libcxx.sh`; its group is `libcxx`,
and its build-info agrees with the toolchains on `llvm`, `recaulk` and `target`.

**`libc++.1.dylib` is `@rpath/libc++.1.dylib`** (from 22.1.8-mavericks.28), at the same path as before,
for good. A program that links it names the directory with an LC_RPATH
(`-Wl,-rpath,/usr/local/mavergreen/libcxx22/lib`), or bundles the dylibs beside itself and names that.
One linked against an earlier libcxx22 by the absolute name still loads this same file, so one copy
runs in any load order (swift proved it on 10.9.5's dyld). `libc++abi.1.dylib` keeps its absolute
install name, which keeps libc++abi single. Never bundle a copy of either with an absolute install name.

**One C++ ABI, the system's.** libc++ is built on `/usr/lib/libc++abi.dylib`, as Apple builds it, and no
libc++abi or libunwind of LLVM's ships. Every C++ program clang22 links statically takes libc++.a and the
system's libc++abi, which it loads only when it binds to it (`tests/unused-cxxabi-test.sh`), and libcxx22's `libc++abi.1.dylib` is not LLVM's: it re-exports the system's and
exports Recaulk's libc++abi back-fills, the names 10.9's lacks that Wowfunhappy's `libc++abi.1.dylib`
exported, so programs built against his still load. Before, a libc++abi of our own sat beside the
system's (Foundation's libobjc uses it) in any Cocoa process, and an exception caught by the copy that
did not throw it crashed. Recaulk (from 20261019.1) back-fills what 10.9's libc++abi lacks, so this
repo's Recaulk pin is also its C++ runtime's. The aligned and sized new and delete moved from
`libc++abi.1.dylib` to `libc++.1.dylib`, which defines them; every name the parity references export
stays reachable through `libc++.1.dylib`. `tests/cxxabi-interop-test.sh` is the gate.

**Catch rules, LLVM 22's, on the system's runtime.** 10.9's libc++abi catches a thrown `nullptr` as no
member pointer, an `int**` as no `const int* const*`, and a null derived pointer as a non-null base.
Recaulk's `__pointer_type_info` and `__pointer_to_member_type_info` vtables (from 20261025.4) answer
those questions instead, with the system's runtime and exception state otherwise untouched. A program
clang22 links statically gets `librecaulk.a`'s copies, hidden in it; libcxx22's `libc++abi.1.dylib`
exports the public ones from `librecaulk-cxxabi-exports.a`, linked ahead of its re-export of the
system's, so a program linked against libcxx22 gets them too. A program linked against an earlier
libcxx22 recorded the system's libc++abi for them and keeps 10.9's rules until relinked, as does a
link that names the system's `-lc++` or `-lc++abi` itself, which comes before `librecaulk.a` at the
link's tail; one built
against Wowfunhappy's `libc++abi.1.dylib` looks them up there, and gets ours. Apple's own libraries
keep 10.9's rules for their own `catch` clauses, and `catch (void *)` of a function pointer stays 10.9's
everywhere: `void*`'s type_info is the system's. `tests/cxxabi-interop-test.sh` runs the cases on both
shapes, and `tests/libcxx-shape-test.sh` checks `libc++abi.1.dylib` exports exactly the two. Before
every release, `tests/libcxxabi-suite-test.sh` runs LLVM's own libc++abi tests on the 10.9 guest in both
shapes, and each result must match `tests/libcxxabi/expected.txt`: 54 pass, and 9 fail for reasons
10.9's runtime gives, each named there. A change to the catch rules that breaks one of the 54, or fixes
one of the 9 without updating the list, stops the release.

Because every link through the cfgs gets those operators from the toolchain's libc++, the cfgs pass
`--mavergreen-own-libcxx` (patches/0007), which has clang treat aligned allocation and sized
deallocation as available for every macOS target. clang marks them unavailable below 10.13 and 10.12
on the assumption that the system's libc++ is the one in use; so marked, an `alignas(64)` type's
`std::vector` storage silently got malloc's 16-byte alignment and `std::make_unique` of it did not
compile. Each standard keeps clang's own default for both. Without the cfgs (`--no-default-config`,
as when building against the system's libc++), clang's gates stand. `tests/smoke-target.sh` checks
both drivers with no flags given, the gates without the cfgs, and that C++03 headers still compile.

One known limit, 10.9's own: its libc++abi places a thrown object 8 bytes past a 16-byte boundary.
clang reads a value caught by value at that alignment since patches/0003, and libc++'s
`std::make_exception_ptr` throws rather than building the object in place there since patches/0004,
but a 16-byte-aligned type
caught BY REFERENCE binds to the object itself, and code using the reference assumes the type's
alignment, so it can still fault on 10.9 to 10.13. clang warns on the throw side ("underaligned
exception object").

Both target `x86_64-apple-macos10.9`, and both are built on the modern arm64 runner in one run — the
native variant is cross-*hosted* using the cross variant as its compiler, so nothing x86_64 is ever
executed during the build. The archives every link names also carry an arm64 slice, so a project can
link `arm64-apple-macos11.0` with its own 11.x SDK (`tests/arm64-link-test.sh`): the compiler-rt builtins
and profile runtime are built a second time for arm64 against the pinned 11.3 SDK, and `librecaulk.a`'s
arm64 slice is Recaulk's `librecaulk-arm64.a`, whose one back-fill, `__cxa_init_primary_exception`, lets
`std::make_exception_ptr` work on macOS 11 to 14 (UNVERIFIED there: no such arm64 machine has run it). `libc++.a` stays x86_64 only. Every variant, the Linux archive too, ships LLVM's `FileCheck`, alone of
LLVM's test utilities, for lit-style checks on 10.9 (`tests/filecheck-test.sh`); `not` and `count` stay out of
the link farm. Their `build-info-*.txt` records must agree on `llvm` and `recaulk`
(conformance compares any key appearing in more than one variant); `variant`, `arch`, `prefix`, `pkg`
and `identifier` are the keys that are supposed to differ.

## Declared state

What a release carries, read by shipyard's `release-state.sh`. Longboat is left out on purpose: it only
installs the guest's SDK for CI, and nothing of it ships.

- upstream: UPSTREAM_VERSION
- recaulk: components/recaulk/version
- llvm22: components/llvm22/version

## Versioning

- port

## Trust

- trust: none: compiler and runtime; no TLS

## Conformance deviations

- standalone-install-name:*/libcxx22/lib/libc++abi.1.dylib: absolute install name keeps one libc++abi per process (revisit: the Drydock C++-runtime checker ships, and shipyard's archive check calls it instead)
- shipyard-cmake-only:build/build-linux.sh: the Linux host compiler bootstraps with the exact Ubuntu CMake locked in build/linux/packages.lock; the shipped CMake product currently has only Mac host binaries. Reconsider when a Linux CMake product is available.
- shipyard-cmake-only:build/configure-linux.sh: configures that same locked Linux bootstrap with Ubuntu CMake; no Mac CMake binary can execute in the baseline container. Reconsider with a Linux CMake product.
- shipyard-cmake-only:build/build-linux-dev.sh: builds the llvm22-dev linux-x86_64 libraries in the same locked container with its Ubuntu CMake. Reconsider with a Linux CMake product.
- shipyard-cmake-only:build/configure-linux-dev.sh: configures that build with the same Ubuntu CMake. Reconsider with a Linux CMake product.
- shipyard-cmake-only:build/build-libcxx-linux.sh: builds libcxx22's Linux shared libraries in the same locked container with its Ubuntu CMake. Reconsider with a Linux CMake product.
- cxxabi:opt/mavergreen/libcxx22/lib/libc++abi.1.dylib: libcxx22's own libc++abi.1.dylib, the file its pkg installs, carried in its Linux archive because a Linux host installs that archive in place of the pkg's payload; exit: the pkg path's grandfathered cxxabi line retires, and this one with it
- arm64:usr/local/mavergreen/libcxx22/lib/*.dylib: remill and baude lift natively on Apple Silicon, so the chain (llvm22, QUEUE 372) needs the family's one libc++ for arm64 (QUEUE 371); revisit if remill drops its arm64 slice or Rosetta lifting is ruled good enough
- arm64:opt/mavergreen/libcxx22/lib/*.dylib: the same fat dylibs, carried in libcxx22's Linux archive in place of the pkg's payload; retires with the line above
- macos-runner:release.yml:on-apple-silicon: installs the arm64-hosted cross toolchain and exercises the shipped Mach-O tools, their arm64 output and the updater signature. Retain until an arm64 macOS guest can prove the same execution and installation on a Linux runner.
- rosetta:build/test-installed-apple-silicon.sh: the arm64-hosted cross compiler emits Mavericks x86_64 witnesses by default. Require Rosetta for the cross package's runtime checks on Apple Silicon until those cross-generated witnesses can run in the Mavericks guest.
- rosetta:tests/target/host-run.sh: preserves the existing Mac runtime-test policy when executing saved x86_64 witnesses on Apple Silicon, including profile-test Rosetta setup. Linux never calls this helper. Reconsider when Mac build jobs can execute the witnesses on an Intel host; before macOS 28 removes Rosetta.

- rosetta:tests/smoke-native.sh: the native-toolchain smoke test primes Rosetta (`softwareupdate --install-rosetta`) and runs the staged x86_64/10.9 `clang++` under `arch -x86_64` to compile and execute a hello-world, proving the shipped native toolchain actually works rather than just looking right on disk. This is the check the cross variant cannot run (its host tools are arm64 by design); only the native leg's shipped x86_64 host clang++ needs it. Availability never gates: it SKIPs when `arch -x86_64 clang++ --version` cannot execute at all (no Rosetta), but once Rosetta demonstrably runs the binary, a compile/link/run failure is treated as a real product defect, not skipped. Reconsider when this validation can run on an x86_64 host (the 10.9 box or an Intel runner) instead of via Rosetta on the arm64 release runner; at the latest before macOS 28 removes Rosetta.
- rosetta:tests/smoke-target.sh: runs a program with over-aligned `std::vector` and `std::make_unique` storage, built with the toolchain's default flags, under `arch -x86_64` where it can, to prove over-aligned allocation (patches/0007) gives 64-byte-aligned storage at run time, and that a global constructor can write to `std::cout` with libc++ linked statically (patches/0006). macOS 26's malloc is 16-byte aligned too, so the run catches the defect under Rosetta as it does on 10.9; where x86_64 cannot run it compiles only and says so. Reconsider when it can run on the 10.9 box or an Intel runner; at the latest before macOS 28 removes Rosetta.
- rosetta:tests/arc-link-test.sh: links an ARC Objective-C program for 10.9 (patches/0005) and runs it under `arch -x86_64` where it can, to prove `__weak`, literals and subscripting work without libarclite. The link half proves the patch on any Mac; the on-mavericks job's run on a 10.9.5 guest is what proves the 10.9 runtime needs no arclite. Reconsider with libcxx-runtime-test's.
- rosetta:tests/libcxx-runtime-test.sh: runs an x86_64/10.9 C++ program against the staged libcxx22 on the arm64 release runner, proving exceptions, iostreams and threads work through the dylibs; it primes Rosetta (`softwareupdate --install-rosetta`) first on a non-x86_64 host. In CI an inability to run x86_64 fails the step (the workflow does not treat its exit 77 as a skip), because this is the only CI proof that an exception thrown in one image is caught in another and that libcxx22 coexists with the system libc++; run locally, the test SKIPs instead. Reconsider when it can run on the 10.9 box or an Intel runner in CI; at the latest before macOS 28 removes Rosetta.
- rosetta:tests/profile-runtime-test.sh: runs `-fprofile-instr-generate` and `--coverage` x86_64/10.9 binaries built by the staged toolchains (cross, then native) on the arm64 release runner, then reads their profiles back with the toolchain's own `llvm-profdata`/`llvm-cov`; it primes Rosetta (`softwareupdate --install-rosetta`) first on a non-x86_64 host. In CI an inability to run x86_64 fails the step, because a profile runtime that links but cannot write a profile is the defect this test exists to catch; run locally, it SKIPs instead. It also passes natively on the 10.9 box (`TC=/usr/local/mavergreen/clang22`). Reconsider when it can run on the 10.9 box or an Intel runner in CI; at the latest before macOS 28 removes Rosetta.
- rosetta:tests/cxxabi-interop-test.sh: runs x86_64/10.9 C++ and Objective-C++ programs, built by the staged toolchains and against the staged libcxx22, on the arm64 release runner, to prove one C++ ABI (the system's /usr/lib/libc++abi.dylib) across our code, the system's C++ and Cocoa; it needs no priming of its own, the earlier Rosetta steps having run. In CI an inability to run x86_64 fails the step, as for libcxx-runtime-test. Under Rosetta the system's libc++abi and dyld are macOS 26's, so this proves the shape only; the on-mavericks job runs it on a 10.9.5 guest, which is the proof of 10.9's own, and publish needs that job. Reconsider when the build jobs can run on an x86_64 host; at the latest before macOS 28 removes Rosetta.
- rosetta:tests/catch-align-test.sh: checks in the IR, on any host, that a value caught by value is read at no more than the exception object's alignment (patches/0003) and that `make_exception_ptr` throws rather than building in place (patches/0004), then runs the program where x86_64 runs, here under Rosetta. macOS 26's libc++abi aligns exception objects to 16, so under Rosetta the run cannot fault for this bug; the IR half and the on-mavericks job's run on a 10.9.5 guest are what catch it. Reconsider with libcxx-runtime-test's.
- rosetta:tests/weak-bind-order-test.sh: checks ld64.lld's weak binding order in the table on any host, then, where x86_64 runs (here under Rosetta), runs the program to see the weak symbols coalesce. macOS 26's dyld does not need the order, so under Rosetta the run half cannot fail for this bug; the table half and the on-mavericks job's run on a 10.9.5 guest are what catch it. Reconsider with libcxx-runtime-test's.
Machine-read by `artifact-facts.sh` as `- <check>:<glob> : <reason>` (one line each, plain glob):

- shipyard-cmake-only:native-bootstrap/*: this tree bootstraps a whole toolchain from nothing on a
  stock 10.9 box, so it cannot presuppose an installed shipyard, and its `cmake` is deliberately not
  whichever one is on `PATH`. `build_tools()` builds cmake 3.19.8 into `toolchains/tools/bin` (the
  newest the 10.9 libc++ can compile — 3.21+ fails) and prepends that to `PATH`; stages A–C then
  configure LLVM 3.9.1/6.0.1/14.0.6 with exactly it, and stage D switches to the `cmake-new` it
  builds later, named through `$CMAKE`. Writing `shipyard-cmake` in stages A–C would substitute a
  different cmake for the one the stage was pinned to and require the pkg on a box that by
  construction has nothing installed. None of these configures a shipyard consumer — no
  `find_package(MavericksShipyard)` is involved — so the runtime refusal never fires here either.
  Revisit if native-bootstrap ever builds this repo's own CMakeLists.txt, or if the shipyard pkg
  becomes a bootstrap prerequisite.
- floor:mavericks-clang-*-cross-*.pkg: the cross toolchain runs on macOS 11 and later (arm64) and only targets 10.9, so its archive's install floor is 11.0, not 10.9.5

## Deferred from family conventions (not artifact-conformance checks)

- **Generic (opt-in) updater icon** — the Sparkle updater ships the standard macOS app icon by
  explicit opt-in (`MAVERICKS_ALLOW_GENERIC_ICON=ON`), embedding no artwork at all, pending a real
  Mavericks-Clang mark. Not the LLVM dragon (trademark, and it would read as official LLVM). See
  `updater/ICON-CREDIT.txt`.
- **SDK not redistributed** — the Apple MacOSX10.9 SDK is not baked into the artifact (Apple's bytes).
  Both toolchains' `SDKs` is a link to `../sdk10-9/SDKs`, which Longboat's `sdk10-9` fills
  (`sudo longboat sdk install 10.9`), and both pkgs refuse to install without `sdk10-9`: what they need
  is the SDK, not Longboat itself (shipyard's ruling, 2026-10-27).
- **No build on 10.9 yet** — the family requires a product's build to run natively on a Mavericks box;
  this repo's does not. `build/build-cross.sh` builds the arm64-hosted cross variant, which needs a
  modern host by nature. `build/build-native.sh` is the one that could run on 10.9 but does not: it
  cross-hosts the native variant on the arm64 runner, using the cross stage it just built as its
  compiler. The capability is proven, not hoped for: on 2026-08-04 the shipped native clang-22 built
  clang+lld 22.1.1 from source on a real 10.9.5 box (about 53 minutes on 12 cores), and on 2026-10-18
  the installed clang22 built this repo's patched 22.1.8 `ld64.lld` there, which passed
  `tests/tbd-arch-test.sh`. What is missing is the recipe: a native mode of `build-native.sh` (the
  installed clang22 as compiler, the 10.9 SDK, shipyard-cmake and ninja from the installed pkgs) that
  produces the same staged, relocatable toolchain and passes the same gates. `native-bootstrap/` is
  not that path: it is Wowfunhappy's original climb from Apple's clang-3.5 seed,
  kept for history. Ends when that native mode exists and is checked against a CI build.

### Linux host variant

The Linux x86_64 tarball serves developers producing Mavericks artifacts on Linux.
It shares this release's LLVM source, patches, Recaulk and target-file export; the SDK
remains separately fetched. It ships clang, lld, the LLVM tools `build/build-linux.sh` names,
libclang and its `clang-c` headers, and libLTO with `llvm-c/lto.h` (cctools' ld64 dlopens it;
`tests/libLTO-test.sh`). Declared gap, queued as "one component set on every host": unlike
the Mac pkgs it lacks libclang-cpp, the shared libc++ (it has libc++.a for Darwin targets only),
a Linux-host libc++ (libcxx22's Linux archive carries one), lib/cmake, the rest of the include/{clang,llvm,llvm-c,lld} headers, llvm-symbolizer,
llvm-cxxfilt, llvm-size, llvm-config, clang-format, clang-scan-deps and the analyzers, and no linux-arm64
archive exists.

`libcxx22-<version>-linux-x86_64.tar.gz` is libcxx22 for a Linux host (`build/build-libcxx-linux.sh`, then
`build/package-libcxx-linux.sh` in collect): the libcxx22 pkg's tree (its manifest and the two Darwin dylibs,
since a Linux host installs this archive in place of the pkg's payload) plus this release's libc++ and
libc++abi built for x86_64 Linux as shared libraries by the pinned clang22, in upstream's per-target layout:
`lib/x86_64-unknown-linux-gnu/libc++.so.1` and `libc++abi.so.1` (regular files named by soname;
`libc++.so.1` has RUNPATH `$ORIGIN` and NEEDS `libc++abi.so.1`), the generic headers in `include/c++/v1`
and Linux's `__config_site` in `include/x86_64-unknown-linux-gnu/c++/v1`, so a 10.9 build on Linux never
reads it. No linker script ships: a consumer links `libc++.so.1` by full path with `-nostdlib++`, adds
`libc++abi.so.1` when its own code throws or catches (lld wants the personality routine's library on the
line), and names their directory with an rpath. Neither needs libatomic; a consumer's 16-byte atomics are
its own objects' libcalls, so it builds with `-mcx16` or links its own `-latomic`. Like the Darwin side it ships
neither `libc++experimental.a` nor the C++ modules sources; revisit when a consumer asks for
`-fexperimental-library` or `import std`. libcxx22 is the family's one libc++ on every host, so a product whose images
pass std objects to each other on Linux links this one rather than carrying its own.
`tests/libcxx-linux-test.sh` checks the shape, the one-libc++ gate (no ELF in the tree but `libc++.so.1`
defines the generic_category guard) and two images agreeing on `generic_category()`; `--self` proves each
check fails on a broken copy.

`llvm22-dev-<version>-linux-x86_64.tar.gz` is a separate build (`build/build-linux-dev.sh`): the
LLVM, clang and lld static libraries, headers, cmake modules and llvm-config for X86 and AArch64, built
by the pinned clang22 (`components/clang22`) against a Linux-host libc++ 22.1.8, position-independent and
without `_FORTIFY_SOURCE`, so they link into a program using its own libc++ (Mavergreen/zig's Linux
build). The darwin dev tarballs use libc++ too; the Linux tools above use GCC 12 and libstdc++.
`tests/llvm-dev-linux-abi-test.sh` refuses libstdc++ symbols, fortified calls and glibc past 2.35. Host bootstrap inputs are locked in `build/linux/base-image`
and `build/linux/packages.lock` (Ubuntu 22.04, GCC 12.3). Each locked version is installed as a .deb
checked against the SHA256 in `build/linux/packages.debs`, which shipyard's `lock-debs.sh` reads from the
signed index of Ubuntu's snapshot archive at the timestamp in `build/linux/apt-snapshot`. Any source may
serve the file: the snapshot, the live archive's pool, or Launchpad, which keeps every published .deb. So
neither the live index dropping a locked version on its next update nor a snapshot outage fails the
build. Moving the snapshot is a deliberate bump, with `packages.lock` and `packages.debs` regenerated.
Shipyard's `apt-sources.sh` and `fetch-debs.sh` do this, staged into the build context with the TLS
roots they verify each source against (`stage-apt-debs.sh`). This is an explicit initial
Linux bootstrap exception to clang22 N−1: revisit once the first supported Linux clang22
release is available. No Linux arm64 variant or distro package is shipped.

### LLVM development libraries (`llvm22-dev`)

Every release also ships `llvm22-dev-<version>-darwin-arm64.tar.gz` and
`llvm22-dev-<version>-darwin-x86_64.tar.gz`, both listed in its `SHA256SUMS`: the LLVM, clang and
lld static libraries, headers, cmake modules and `llvm-config` out of the same build, packed by
`build/package-llvm-dev.sh` (the arm64 one also carries the x86_64/10.9 `libc++.a` and its
headers). They are for products that link LLVM statically, not for compiling with clang22; the
Zig-for-Mavericks product downloads them from the clang22 release it pins and verifies them
against that release's `SHA256SUMS`. They are not a pkg and have no updater feed.
