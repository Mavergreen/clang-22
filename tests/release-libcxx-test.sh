#!/bin/sh
# platform: host-agnostic
# Linux builds, checks and packages libcxx22 and its updater. The Apple Silicon
# job runs the cross compiler's libcxx22 checks using the matching test libraries.
# Collection signs the package, tests the feed and includes it in the release.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/.."
W="$ROOT/.github/workflows/release.yml"

res="$(awk '
  # Every piece is counted, not only located: a second copy of one (a stray relink after the upload,
  # say) would otherwise pass, since the order check sees only the first.
  function mark(k) { cnt[k]++; if (!(k in at)) at[k] = NR }
  /^  [a-z][a-z-]*:$/ { job = $1; sub(/:$/, "", job); up = 0; next }
  /^      - / { up = 0 }
  job == "build-cross" {
    if ($0 ~ /^ *run: sh build\/build-cross\.sh$/) mark("cross")
    if ($0 ~ /^ *(run: )?sh build\/build-libcxx\.sh$/) mark("relink")
    if ($0 ~ /^ *(run: )?sh tests\/libcxx-shape-test\.sh$/) mark("shape")
    if ($0 ~ /sh build\/build-libcxx-updater\.sh "\$MAVERICKS_BUILD_ROOT\/clang-updater-libcxx"$/) mark("updater")
    if ($0 ~ /UPD_APP="\$MAVERICKS_BUILD_ROOT\/clang-updater-libcxx\/libcxx22-updater\.app" sh build\/package-libcxx-pkg\.sh/) mark("package")
    if ($0 ~ /^ *uses: actions\/upload-artifact@/) uploading = NR
    if ($0 ~ /^ *name: variant-libcxx$/ && uploading && NR - uploading < 3) { up = 1; mark("upload") }
    if (up && $0 ~ /^ *dist\/libcxx\*\.pkg$/) mark("uppkg")
    if (up && $0 ~ /^ *dist\/build-info-libcxx\.txt$/) mark("upinfo")
  }
  job == "collect" {
    if ($0 ~ /^ *- uses: actions\/download-artifact@/) downloading = NR
    if ($0 ~ /^ *with: \{ name: variant-libcxx, path: dist \}$/ && downloading && NR - downloading == 1) mark("download")
    if ($0 ~ /--product libcxx22( |$)/) mark("sign")
    if ($0 ~ /for a in .*libcxx22\.xml/) mark("loop")
    if ($0 ~ /^ *dist\/libcxx22\*\.xml$/) mark("combined")
  }
  END {
    n = split("cross relink shape updater package upload uppkg upinfo", seq, " ")
    for (i = 1; i <= n; i++) if (!(seq[i] in at)) { print "missing build-cross piece: " seq[i]; exit }
    for (i = 1; i <= n; i++) if (cnt[seq[i]] > 1) { print "build-cross piece appears " cnt[seq[i]] " times: " seq[i]; exit }
    m = split("cross relink shape updater package upload", ord, " ")
    for (i = 2; i <= m; i++) if (at[ord[i]] <= at[ord[i-1]]) { print "out of order: " ord[i] " must follow " ord[i-1]; exit }
    k = split("download sign loop combined", cs, " ")
    for (i = 1; i <= k; i++) if (!(cs[i] in at)) { print "missing collect piece: " cs[i]; exit }
    for (i = 1; i <= k; i++) if (cnt[cs[i]] > 1) { print "collect piece appears " cnt[cs[i]] " times: " cs[i]; exit }
    print "ok"
  }' "$W")"
[ "$res" = ok ] || { echo "FAIL: release.yml libcxx22 wiring: $res"; exit 1; }

apple="$(sed -n '/^  on-apple-silicon:$/,/^  scan:$/p' "$W")"
printf '%s\n' "$apple" | grep -q 'name: clang22-libcxx-test'
printf '%s\n' "$apple" | grep -q 'export LIBCXX_LIB='
grep -q 'libcxx-runtime cxxabi-interop' "$ROOT/build/test-installed-apple-silicon.sh"
grep -q '^LIBCXX_ARCH=arm64 LIBCXX_LIB=/usr/local/mavergreen/libcxx22/lib sh tests/libcxx-runtime-test.sh$' "$ROOT/build/test-installed-apple-silicon.sh" \
  || { echo "FAIL: on-apple-silicon does not run libcxx22's arm64 slice (QUEUE 371)"; exit 1; }
printf '%s\n' "$apple" | grep -q 'with: { name: variant-libcxx, path: dist }' \
  || { echo "FAIL: on-apple-silicon does not install libcxx22's pkg"; exit 1; }
grep -q -- '--host-arch x86_64,arm64 ' "$ROOT/build/package-libcxx-pkg.sh" \
  || { echo "FAIL: libcxx22's pkg is not universal (--host-arch x86_64,arm64)"; exit 1; }
grep -q -- '--arch x86_64 --arch arm64 ' "$ROOT/build/build-libcxx-updater.sh" \
  || { echo "FAIL: libcxx22's updater is not universal"; exit 1; }

# The libcxx22 sign call, the whole continued command: its floor, title, pkg and feed dir.
call="$(awk '
  /sign_and_appcast\.sh" \\$/ { on = 1; c = "" }
  on { c = c $0 "\n"; if ($0 !~ /\\$/) { if (c ~ /--product libcxx22( |\n)/) printf "%s", c; on = 0 } }' "$W")"
[ -n "$call" ] || { echo "FAIL: release.yml has no sign_and_appcast.sh call for --product libcxx22"; exit 1; }
for f in '--min-os 10.9.5' '--channel-title "libc++ 22 for Mavericks"' '--pkg "$LPKG"' '--feed-dir dist'; do
  printf '%s' "$call" | grep -qF -- "$f" \
    || { echo "FAIL: release.yml's libcxx22 sign_and_appcast.sh call lacks $f"; exit 1; }
done
grep -qF 'LPKG="$(ls dist/libcxx*.pkg | head -1)"' "$W" \
  || { echo "FAIL: release.yml does not take the libcxx pkg from ls dist/libcxx*.pkg"; exit 1; }
echo "OK release-libcxx-test"
