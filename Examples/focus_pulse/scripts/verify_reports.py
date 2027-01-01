#!/usr/bin/env python3
"""Validates FocusPulseHarness verification reports across cold, warm-restart, and negative-control passes."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any


def load_json(path: Path) -> dict[str, Any]:

    with path.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def fail(message: str) -> None:

    print(f"VERIFY_REPORTS ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def check_common_runtime(report: dict[str, Any], label: str) -> None:

    if not report.get("linkage", {}).get("singleSDKIdentityVerified"):
        fail(f"[{label}] singleSDKIdentityVerified is false")

    ca = report.get("coreAnimationRuntime", {})
    if not ca.get("allChecksPassed"):
        fail(f"[{label}] coreAnimationRuntime.allChecksPassed is false: limitations={ca.get('limitations')}")

    pill_verdict = ca.get("pillInterruptionVerdict", {})
    if not pill_verdict.get("passed"):
        fail(f"[{label}] pillInterruptionVerdict failed: {pill_verdict}")

    if ca.get("detachHostsSampledCount", 0) < 3:
        fail(f"[{label}] detachHostsSampledCount < 3: {ca.get('detachHostsSampledCount')}")
    if ca.get("activeKeysBeforeDetach", 0) <= 0:
        fail(f"[{label}] activeKeysBeforeDetach <= 0: {ca.get('activeKeysBeforeDetach')}")
    if ca.get("activeKeysAfterDetachDirect", -1) != 0:
        fail(f"[{label}] activeKeysAfterDetachDirect != 0: {ca.get('activeKeysAfterDetachDirect')}")
    if not ca.get("detachClearedAnimations"):
        fail(f"[{label}] detachClearedAnimations is false")

    if ca.get("mountedDeactivateHostsSampledCount", 0) < 3:
        fail(f"[{label}] mountedDeactivateHostsSampledCount < 3: {ca.get('mountedDeactivateHostsSampledCount')}")
    if ca.get("activeKeysBeforeMountedDeactivate", 0) <= 0:
        fail(f"[{label}] activeKeysBeforeMountedDeactivate <= 0: {ca.get('activeKeysBeforeMountedDeactivate')}")
    if ca.get("activeKeysAfterMountedDeactivateDirect", -1) != 0:
        fail(
            f"[{label}] activeKeysAfterMountedDeactivateDirect != 0: "
            f"{ca.get('activeKeysAfterMountedDeactivateDirect')}"
        )
    if not ca.get("mountedDeactivateClearedAnimations"):
        fail(f"[{label}] mountedDeactivateClearedAnimations is false")

    caps = {entry["capability"]: entry for entry in report.get("simulatedCapabilities", [])}
    for name, min_updates in [
        ("focus", 1),
        ("activeApp", 1),
        ("system.battery", 1),
        ("system.displaySleep", 2),
    ]:
        entry = caps.get(name)
        if not entry:
            fail(f"[{label}] missing simulatedCapabilities entry for {name}")
        if not entry.get("observedValueMatched"):
            fail(f"[{label}] {name} observedValueMatched is false")
        if entry.get("liveUpdateCount", 0) < min_updates:
            fail(f"[{label}] {name} liveUpdateCount={entry.get('liveUpdateCount')} < {min_updates}")
        if entry.get("listenerCountWhileActive") != 1:
            fail(f"[{label}] {name} listenerCountWhileActive != 1")
        if entry.get("listenerCountAfterTeardown") != 0:
            fail(f"[{label}] {name} listenerCountAfterTeardown != 0")
        if entry.get("postTeardownDeliveryCount") != 0:
            fail(f"[{label}] {name} postTeardownDeliveryCount != 0")
        if not entry.get("verified"):
            fail(f"[{label}] {name} verified is false")


def main() -> None:

    parser = argparse.ArgumentParser(description="Validate FocusPulseHarness verification reports.")
    parser.add_argument("--cold", type=Path, required=True, help="Pass 1 (cold start) JSON report.")
    parser.add_argument("--restart", type=Path, required=True, help="Pass 2 (warm restart) JSON report.")
    parser.add_argument(
        "--missing-snapshot",
        type=Path,
        required=True,
        help="Pass 3 (negative control with runtimeSnapshot stripped) JSON report.",
    )
    parser.add_argument(
        "--missing-snapshot-exit",
        type=int,
        required=True,
        help="Process exit code observed from the missing-snapshot negative control run.",
    )
    args = parser.parse_args()

    cold = load_json(args.cold)
    restart = load_json(args.restart)
    missing = load_json(args.missing_snapshot)

    # 1. Cold pass checks
    if not cold.get("overallPassed"):
        fail("[cold] overallPassed is false")
    check_common_runtime(cold, "cold")

    cold_sr = cold.get("settingsAndRestoration", {})
    if cold_sr.get("restoredSettingsFromStorage"):
        fail("[cold] restoredSettingsFromStorage should be false on clean state")
    if cold_sr.get("restoredSessionSnapshot"):
        fail("[cold] restoredSessionSnapshot should be false on clean state")
    if cold_sr.get("missingSessionSnapshotDetected"):
        fail("[cold] missingSessionSnapshotDetected should be false on clean state")
    if cold_sr.get("crossRestartStateRestored"):
        fail("[cold] crossRestartStateRestored should be false on clean state")
    if cold_sr.get("preActionSnapshot", {}).get("pulseCount") != 0:
        fail(f"[cold] expected preActionSnapshot.pulseCount == 0, got {cold_sr.get('preActionSnapshot')}")

    cold_saved = cold_sr.get("savedSessionAtTeardown", {})
    if cold_saved.get("pulseCount", 0) <= 0:
        fail(f"[cold] expected savedSessionAtTeardown.pulseCount > 0, got {cold_saved}")

    # 2. Warm restart pass checks (must restore exact pre-action snapshot matching Pass 1 teardown)
    if not restart.get("overallPassed"):
        fail("[restart] overallPassed is false")
    check_common_runtime(restart, "restart")

    restart_sr = restart.get("settingsAndRestoration", {})
    if not restart_sr.get("restoredSettingsFromStorage"):
        fail("[restart] restoredSettingsFromStorage is false")
    if not restart_sr.get("restoredSessionSnapshot"):
        fail("[restart] restoredSessionSnapshot is false")
    if restart_sr.get("missingSessionSnapshotDetected"):
        fail("[restart] missingSessionSnapshotDetected should be false")
    if not restart_sr.get("expectedRestorationChecked"):
        fail("[restart] expectedRestorationChecked is false (missing --expect-restored-from?)")
    if not restart_sr.get("sessionRestorationMatchesExpected"):
        fail("[restart] sessionRestorationMatchesExpected is false")
    if not restart_sr.get("crossRestartStateRestored"):
        fail("[restart] crossRestartStateRestored is false")

    restart_pre = restart_sr.get("preActionSnapshot", {})
    if restart_pre != cold_saved:
        fail(f"[restart] preActionSnapshot {restart_pre} != cold savedSessionAtTeardown {cold_saved}")
    if restart_sr.get("persistedPulseCountAfterRestore") != cold_saved.get("pulseCount"):
        fail(
            f"[restart] persistedPulseCountAfterRestore={restart_sr.get('persistedPulseCountAfterRestore')} "
            f"!= cold saved pulseCount={cold_saved.get('pulseCount')}"
        )

    # 3. Missing-snapshot negative control checks (settings present, runtimeSnapshot stripped)
    if args.missing_snapshot_exit == 0:
        fail("[missing-snapshot] Harness exited 0 when runtimeSnapshot was removed; expected non-zero failure")
    if missing.get("overallPassed"):
        fail("[missing-snapshot] overallPassed must be false when runtimeSnapshot is missing")

    missing_sr = missing.get("settingsAndRestoration", {})
    if not missing_sr.get("restoredSettingsFromStorage"):
        fail("[missing-snapshot] expected restoredSettingsFromStorage == true (preferences kept intact)")
    if missing_sr.get("restoredSessionSnapshot"):
        fail("[missing-snapshot] expected restoredSessionSnapshot == false")
    if not missing_sr.get("missingSessionSnapshotDetected"):
        fail("[missing-snapshot] expected missingSessionSnapshotDetected == true")
    if missing_sr.get("crossRestartStateRestored"):
        fail("[missing-snapshot] crossRestartStateRestored falsely reported true without runtimeSnapshot")
    if missing_sr.get("preActionSnapshot", {}).get("pulseCount") != 0:
        fail(
            f"[missing-snapshot] expected preActionSnapshot.pulseCount == 0, "
            f"got {missing_sr.get('preActionSnapshot')}"
        )

    print(
        "verify_reports PASSED: "
        f"cold_saved_pulses={cold_saved.get('pulseCount')}, "
        f"restart_pre_action_pulses={restart_pre.get('pulseCount')}, "
        f"missing_snapshot_exit={args.missing_snapshot_exit}, "
        f"missing_snapshot_detected={missing_sr.get('missingSessionSnapshotDetected')}, "
        f"pill_retarget_from={restart['coreAnimationRuntime']['pillInterruptionVerdict'].get('replacementFromX')}, "
        f"detach_direct={restart['coreAnimationRuntime'].get('activeKeysBeforeDetach')}->"
        f"{restart['coreAnimationRuntime'].get('activeKeysAfterDetachDirect')}, "
        f"mounted_deactivate_direct={restart['coreAnimationRuntime'].get('activeKeysBeforeMountedDeactivate')}->"
        f"{restart['coreAnimationRuntime'].get('activeKeysAfterMountedDeactivateDirect')}"
    )


if __name__ == "__main__":
    main()
