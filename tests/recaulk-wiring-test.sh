#!/bin/sh
# platform: host-agnostic
# Static wiring check: the toolchain links Recaulk (librecaulk.a + include/recaulk), and nothing
# tracked still names macports-legacy-support's old artifacts or pin.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
cd "$ROOT"
fail() { echo "FAIL $*"; exit 1; }

# 1. no stale references (history lives in native-bootstrap/ and release-notes/)
stale="$(git grep -n -E 'libMacportsLegacySupport|include/LegacySupport|LegacySupport/|MLS_VERSION|fetch-legacy-support|mavericks-legacysupport' \
  -- . ':!native-bootstrap' ':!release-notes' ':!tests/recaulk-wiring-test.sh' || true)"
[ -z "$stale" ] || fail "stale legacy-support references:
$stale"

# 2. both cfgs carry the Recaulk lines
B=build/build-cross.sh
n="$(grep -c -x -F "  '-isystem <CFGDIR>/../include/recaulk' \\" "$B" || true)"
[ "$n" = 2 ] || fail "$B: want 2 recaulk -isystem cfg lines, got $n"
# At the tail of the link (`$`), so a program's own definitions win: tests/own-cxxabi-link-test.sh.
n="$(grep -c -x -F "  '\$-Wl,<CFGDIR>/../lib/librecaulk-rest.a' \\" "$B" || true)"
[ "$n" = 2 ] || fail "$B: want 2 tail librecaulk-rest.a cfg lines, got $n"
# Never librecaulk.a beside librecaulk-libsystem.a: the two share members, which -all_load loads twice.
n="$(grep -c -F "<CFGDIR>/../lib/librecaulk.a'" "$B" || true)"
[ "$n" = 0 ] || fail "$B: a cfg names librecaulk.a beside librecaulk-libsystem.a ($n lines)"
# Its libSystem-overriding members AHEAD of the inputs, so -lSystem named first still binds Recaulk's:
# tests/recaulk-libsystem-order-test.sh.
n="$(grep -c -x -F "  '-Wl,<CFGDIR>/../lib/librecaulk-libsystem.a' \\" "$B" || true)"
[ "$n" = 2 ] || fail "$B: want 2 head librecaulk-libsystem.a cfg lines, got $n"

# 3. the libc++ build's compile and link flags
grep '^RC=' "$B" | grep -q -F -e '-isystem $RECAULK_INC/recaulk' || fail "RC lacks -isystem \$RECAULK_INC/recaulk"
n="$(grep 'RUNTIMES_.*_LINKER_FLAGS' "$B" | grep -c -F '=$RECAULK_A"' || true)"
[ "$n" = 2 ] || fail "want 2 RUNTIMES_*_LINKER_FLAGS lines ending =\$RECAULK_A\", got $n"
if grep '^RC=' "$B" | grep -q -F -e '-include'; then
  fail "RC force-includes a header; Recaulk's <stdlib.h> declares aligned_alloc and <pthread/qos.h> the QoS API"
fi
private="$(git ls-files build/shim; git grep -n -F 'mavericks-compat' -- . ':!native-bootstrap' ':!release-notes' ':!tests/recaulk-wiring-test.sh' || true)"
[ -z "$private" ] || fail "private aligned_alloc/QoS back-fills or their include/mavericks-compat overlay remain; Recaulk provides both:
$private"

# 4. the Declared state names the Recaulk pin, not versions.sh: a bump of it is what releases
decl="$(sed -n '/^## Declared state/,/^## /p' INGREDIENTS.md)"
printf '%s\n' "$decl" | grep -q -F -- '- recaulk: components/recaulk/version' \
  || fail "INGREDIENTS.md's Declared state does not name components/recaulk/version"
if printf '%s\n' "$decl" | grep -q -F 'build/versions.sh'; then fail "the Declared state names build/versions.sh"; fi

# 5. no repo-local Renovate manager: shipyard's shared preset tracks the pin
if grep -q -F 'components/recaulk/version' .github/renovate.json; then
  fail "renovate.json names components/recaulk/version (shared preset already tracks it)"
fi

# 6. both packagers record recaulk in build-info
for f in build/package-cross-pkg.sh build/package-native-pkg.sh; do
  grep -q -F 'recaulk="$RECAULK_VERSION"' "$f" || fail "$f does not pass recaulk=\"\$RECAULK_VERSION\""
done
echo "PASS recaulk wiring"
