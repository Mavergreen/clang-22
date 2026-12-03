#!/bin/sh
# platform: host-agnostic
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/darwin-acceptance.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/scripts"
: > "$work/scripts/lib.sh"
cat > "$work/bin/uname" <<'EOF'
#!/bin/sh
case "$1" in -s) echo Linux ;; -m) echo x86_64 ;; esac
EOF
# versions.sh will source Shipyard later. The execution gate must reject Linux first, even
# without an available SDK, toolchain or installed package.
chmod +x "$work/bin/uname"
export PATH="$work/bin:$PATH" SHIPYARD_SCRIPTS="$work/scripts"
for test in smoke-native.sh arm64-link-test.sh; do
  status=0
  REQUIRE_DARWIN_EXECUTION=1 sh "$root/tests/$test" > "$work/output" 2>&1 || status=$?
  [ "$status" -eq 1 ] && grep -F 'requires execution on' "$work/output" || {
    cat "$work/output" >&2
    echo "FAIL: $test did not fail closed on Linux (exit $status)" >&2
    exit 1
  }
done
echo 'PASS Darwin acceptance fails closed when target execution is required'
