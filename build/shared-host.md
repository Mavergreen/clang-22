# Standalone Clang and lld host build

This opt-in Linux x86_64 build exercises the shared LLVM migration before the release workflow switches. It stages the host tools and development files. Target runtimes, SDK setup, driver configs, signing, packages and updater metadata remain separate. Use private directories on local disk.

1. Verify the upstream source archive as in `build/fetch-llvm-source.sh`. Unpack a pristine tree into `SOURCE` and run `sh build/apply-shared-patches.sh "$SOURCE"` with SHIPYARD_SCRIPTS set. The regular fetch script applies the monolithic patch set. Set `BOOTSTRAP` to a verified Linux clang22 prefix with its SDK configured, and `BUILD` to a fresh common build directory. The trial used clang22 22.1.8-mavericks.52. Put shipyard-cmake on PATH and set SHIPYARD_SCRIPTS to the installed shipyard scripts directory.
2. Prepare three separate staging parents under `STAGES`, named `linux`, `x86_64` and `arm64`. Each needs sibling directories named `llvm22` and `libcxx22` from verified archives. Check archive hashes against the pinned releases before extraction. The script checks product metadata and selected files only. Use llvm22 22.1.8-mavericks.5 Linux with both its Darwin and Linux payloads. Combine the Darwin and Linux payloads of libcxx22 22.1.8-mavericks.52. The Darwin builds use the Linux LLVM generator. Use absolute paths without spaces and leave DESTDIR unset.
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
- Before connecting the release workflow, break the bootstrap release cycle in llvm-22, teach shipyard to fetch verified siblings, and exercise standalone extraction, upgrades from .52, interrupted installs and rollback with the real updater.
