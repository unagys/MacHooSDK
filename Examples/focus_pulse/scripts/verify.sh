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
inspects real Mach-O linkage, runs scoped tests, and runs three FocusPulseHarness
verification passes (cold start, warm cross-restart restoration checked against
Pass 1's saved teardown snapshot, and a missing-runtimeSnapshot negative control)
with native PNG captures and machine-readable JSON reports.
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
mkdir -p "$OUT_DIR/shots" "$OUT_DIR/shots_restart" "$OUT_DIR/shots_missing_snapshot" "$OUT_DIR/shots_flipped_setting"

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
MISSING_STATE_FILE="$OUT_DIR/harness_state_missing_snapshot.json"
FLIPPED_STATE_FILE="$OUT_DIR/harness_state_flipped_haptics.json"
rm -f \
    "$STATE_FILE" \
    "$MISSING_STATE_FILE" \
    "$FLIPPED_STATE_FILE" \
    "$OUT_DIR/report_cold.json" \
    "$OUT_DIR/report_restart.json" \
    "$OUT_DIR/report_missing_snapshot.json" \
    "$OUT_DIR/report_flipped_setting.json"

COLD_RUN_ID="$(uuidgen)"
RESTART_RUN_ID="$(uuidgen)"
MISSING_RUN_ID="$(uuidgen)"
FLIPPED_RUN_ID="$(uuidgen)"

echo "==> Run FocusPulseHarness verification pass 1 (cold state)"
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots" \
    --report "$OUT_DIR/report_cold.json" \
    --state-file "$STATE_FILE" \
    --run-id "$COLD_RUN_ID"

echo "==> Run FocusPulseHarness verification pass 2 (cross-restart state restoration)"
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots_restart" \
    --report "$OUT_DIR/report_restart.json" \
    --state-file "$STATE_FILE" \
    --expect-restored-from "$OUT_DIR/report_cold.json" \
    --run-id "$RESTART_RUN_ID"

echo "==> Run FocusPulseHarness verification pass 3 (negative control: missing runtimeSnapshot)"
python3 - "$STATE_FILE" "$MISSING_STATE_FILE" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    envelope = json.load(fh)
entries = envelope.get("entriesBase64", {})
removed = entries.pop("runtimeSnapshot", None)
if removed is None:
    print("ERROR: expected runtimeSnapshot in state file before stripping", file=sys.stderr)
    sys.exit(1)
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    json.dump(envelope, fh, indent=2, sort_keys=True)
PY

set +e
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots_missing_snapshot" \
    --report "$OUT_DIR/report_missing_snapshot.json" \
    --state-file "$MISSING_STATE_FILE" \
    --run-id "$MISSING_RUN_ID"
MISSING_EXIT=$?
set -e

echo "==> Run FocusPulseHarness verification pass 4 (negative control: flipped hapticsEnabled)"
python3 - "$STATE_FILE" "$FLIPPED_STATE_FILE" <<'PY'
import base64, json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    envelope = json.load(fh)
entries = envelope.get("entriesBase64", {})
raw_b64 = entries.get("hapticsEnabled")
if raw_b64 is None:
    print("ERROR: expected hapticsEnabled in state file before flipping", file=sys.stderr)
    sys.exit(1)
current = json.loads(base64.b64decode(raw_b64).decode("utf-8"))
flipped = json.dumps(not current).encode("utf-8")
entries["hapticsEnabled"] = base64.b64encode(flipped).decode("ascii")
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    json.dump(envelope, fh, indent=2, sort_keys=True)
PY

set +e
"$HARNESS_BIN" --verify \
    --shots "$OUT_DIR/shots_flipped_setting" \
    --report "$OUT_DIR/report_flipped_setting.json" \
    --state-file "$FLIPPED_STATE_FILE" \
    --expect-restored-from "$OUT_DIR/report_restart.json" \
    --run-id "$FLIPPED_RUN_ID"
FLIPPED_EXIT=$?
set -e

echo "==> Validate cold, restart, missing-snapshot, and flipped-setting reports (+ validator self-tests)"
python3 "$SCRIPT_DIR/verify_reports.py" \
    --cold "$OUT_DIR/report_cold.json" \
    --cold-run-id "$COLD_RUN_ID" \
    --restart "$OUT_DIR/report_restart.json" \
    --restart-run-id "$RESTART_RUN_ID" \
    --missing-snapshot "$OUT_DIR/report_missing_snapshot.json" \
    --missing-snapshot-exit "$MISSING_EXIT" \
    --missing-run-id "$MISSING_RUN_ID" \
    --flipped-setting "$OUT_DIR/report_flipped_setting.json" \
    --flipped-setting-exit "$FLIPPED_EXIT" \
    --flipped-setting-run-id "$FLIPPED_RUN_ID" \
    --flipped-setting-field "hapticsEnabled" \
    --self-test

echo "==> Verification complete. Artifacts written to: $OUT_DIR"
