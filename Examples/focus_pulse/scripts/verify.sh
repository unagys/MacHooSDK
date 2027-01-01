#!/usr/bin/env zsh
set -euo pipefail

# Standalone verification script for the public FocusPulse MacHooSDK example.
# Uses only public SwiftPM dependencies unless MACHOO_LOCAL_SDK is explicitly set.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PACKAGE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR=""
SCRATCH_PATH=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            OUT_DIR="$2"
            shift 2
            ;;
        --scratch-path)
            SCRATCH_PATH="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./scripts/verify.sh [--out <dir>] [--scratch-path <dir>]

Builds FocusPulseExtension (dynamic library) and FocusPulseHarness (executable),
inspects real Mach-O linkage, runs scoped tests, and runs two FocusPulseHarness
verification passes (initial + cross-restart state restoration) with native PNG
captures and machine-readable JSON reports.
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

if [[ -z "$OUT_DIR" ]]; then
    OUT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/focus-pulse-verify.XXXXXX")"
fi
mkdir -p "$OUT_DIR/shots" "$OUT_DIR/shots_restart"

BUILD_ARGS=()
if [[ -n "$SCRATCH_PATH" ]]; then
    BUILD_ARGS+=(--scratch-path "$SCRATCH_PATH")
fi

cd "$PACKAGE_DIR"

echo "==> Environment"
swift --version
if [[ -n "${MACHOO_LOCAL_SDK:-}" ]]; then
    echo "SDK override: MACHOO_LOCAL_SDK is set"
else
    echo "SDK dependency: public pinned MacHooSDK (Package.resolved)"
fi

echo "==> Build dynamic library FocusPulseExtension"
t0=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
swift build "${BUILD_ARGS[@]}" --product FocusPulseExtension
t1=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
echo "Build FocusPulseExtension elapsed_sec=$(python3 -c "print(f'{$t1 - $t0:.2f}')")"

echo "==> Build executable FocusPulseHarness"
t2=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
swift build "${BUILD_ARGS[@]}" --product FocusPulseHarness
t3=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
echo "Build FocusPulseHarness elapsed_sec=$(python3 -c "print(f'{$t3 - $t2:.2f}')")"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
DYLIB_PATH="$BIN_DIR/libFocusPulseExtension.dylib"
HARNESS_BIN="$BIN_DIR/FocusPulseHarness"

if [[ ! -f "$DYLIB_PATH" ]]; then
    echo "ERROR: Expected dynamic library missing at $DYLIB_PATH" >&2
    exit 1
fi
if [[ ! -x "$HARNESS_BIN" ]]; then
    echo "ERROR: Expected executable missing at $HARNESS_BIN" >&2
    exit 1
fi

echo "==> Inspect Mach-O linkage (otool -L)"
{
    echo "# libFocusPulseExtension.dylib"
    otool -L "$DYLIB_PATH"
    echo ""
    echo "# FocusPulseHarness"
    otool -L "$HARNESS_BIN"
} | tee "$OUT_DIR/linkage_otool.txt"

echo "==> Run scoped SwiftPM tests"
t4=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
swift test "${BUILD_ARGS[@]}" --filter FocusPulseTests
t5=$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')
echo "Scoped tests elapsed_sec=$(python3 -c "print(f'{$t5 - $t4:.2f}')")"

STATE_FILE="$OUT_DIR/harness_state.json"
rm -f "$STATE_FILE"

echo "==> Run FocusPulseHarness verification pass 1 (cold state)"
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots" \
    --report "$OUT_DIR/report_cold.json" \
    --state-file "$STATE_FILE"

echo "==> Run FocusPulseHarness verification pass 2 (cross-restart state restoration)"
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots_restart" \
    --report "$OUT_DIR/report_restart.json" \
    --state-file "$STATE_FILE"

python3 - "$OUT_DIR/report_restart.json" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    report = json.load(fh)
restored = report["settingsAndRestoration"]["crossRestartStateRestored"]
single_sdk = report["linkage"]["singleSDKIdentityVerified"]
ca_ok = report["coreAnimationRuntime"]["allChecksPassed"]
passed = report["overallPassed"]
print(f"Restart report summary: overallPassed={passed} singleSDK={single_sdk} caPassed={ca_ok} crossRestartRestored={restored}")
if not (passed and restored and single_sdk and ca_ok):
    sys.exit(1)
PY

echo "==> Verification complete. Artifacts written to: $OUT_DIR"
