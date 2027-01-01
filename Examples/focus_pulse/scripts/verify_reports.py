#!/usr/bin/env python3
"""Validates FocusPulseHarness verification reports across cold, warm-restart, and negative-control passes."""

from __future__ import annotations

import argparse
import copy
import json
import sys
from pathlib import Path
from typing import Any


class VerificationError(Exception):

    pass


REQUIRED_SNAPSHOT_FIELDS = (
    "pulseCount",
    "phase",
    "cadence",
    "sessionLabel",
    "targetMinutes",
    "cooldownMinutes",
    "settingsCadence",
    "autoPauseOnLowPower",
    "hapticsEnabled",
    "accentHex",
)


def load_json(path: Path) -> dict[str, Any]:

    with path.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def check_snapshot_schema(snapshot: dict[str, Any], label: str) -> None:

    for field in REQUIRED_SNAPSHOT_FIELDS:
        if field not in snapshot:
            raise VerificationError(f"[{label}] snapshot missing required field '{field}': {snapshot}")


def check_unrelated_gates_passed(report: dict[str, Any], label: str) -> None:

    """Verifies every non-restoration gate (linkage, CA, capabilities, permissions, settings, keepouts)."""

    if not report.get("linkage", {}).get("singleSDKIdentityVerified"):
        raise VerificationError(f"[{label}] singleSDKIdentityVerified is false")

    ca = report.get("coreAnimationRuntime", {})
    if not ca.get("allChecksPassed"):
        raise VerificationError(f"[{label}] coreAnimationRuntime.allChecksPassed is false: {ca.get('limitations')}")

    pill_verdict = ca.get("pillInterruptionVerdict", {})
    if not pill_verdict.get("passed"):
        raise VerificationError(f"[{label}] pillInterruptionVerdict failed: {pill_verdict}")
    if pill_verdict.get("attachedAnimationClass") != "CASpringAnimation":
        raise VerificationError(
            f"[{label}] expected attachedAnimationClass == 'CASpringAnimation', got {pill_verdict}"
        )
    if pill_verdict.get("attachedFromX") is None or pill_verdict.get("attachedToX") is None:
        raise VerificationError(f"[{label}] missing attachedFromX/attachedToX on pillInterruptionVerdict: {pill_verdict}")

    if ca.get("detachHostsSampledCount", 0) < 3:
        raise VerificationError(f"[{label}] detachHostsSampledCount < 3: {ca.get('detachHostsSampledCount')}")
    if ca.get("activeKeysBeforeDetach", 0) <= 0:
        raise VerificationError(f"[{label}] activeKeysBeforeDetach <= 0: {ca.get('activeKeysBeforeDetach')}")
    if ca.get("activeKeysAfterDetachDirect", -1) != 0:
        raise VerificationError(f"[{label}] activeKeysAfterDetachDirect != 0: {ca.get('activeKeysAfterDetachDirect')}")
    if not ca.get("detachClearedAnimations"):
        raise VerificationError(f"[{label}] detachClearedAnimations is false")

    if ca.get("mountedDeactivateHostsSampledCount", 0) < 3:
        raise VerificationError(
            f"[{label}] mountedDeactivateHostsSampledCount < 3: {ca.get('mountedDeactivateHostsSampledCount')}"
        )
    if ca.get("activeKeysBeforeMountedDeactivate", 0) <= 0:
        raise VerificationError(
            f"[{label}] activeKeysBeforeMountedDeactivate <= 0: {ca.get('activeKeysBeforeMountedDeactivate')}"
        )
    if ca.get("activeKeysAfterMountedDeactivateDirect", -1) != 0:
        raise VerificationError(
            f"[{label}] activeKeysAfterMountedDeactivateDirect != 0: "
            f"{ca.get('activeKeysAfterMountedDeactivateDirect')}"
        )
    if not ca.get("mountedDeactivateClearedAnimations"):
        raise VerificationError(f"[{label}] mountedDeactivateClearedAnimations is false")

    caps = {entry["capability"]: entry for entry in report.get("simulatedCapabilities", [])}
    for name, min_updates in [
        ("focus", 1),
        ("activeApp", 1),
        ("system.battery", 1),
        ("system.displaySleep", 2),
        ("sleepAssertion", 1),
        ("haptics", 1),
    ]:
        entry = caps.get(name)
        if not entry:
            raise VerificationError(f"[{label}] missing simulatedCapabilities entry for {name}")
        if not entry.get("observedValueMatched"):
            raise VerificationError(f"[{label}] {name} observedValueMatched is false")
        if entry.get("liveUpdateCount", 0) < min_updates:
            raise VerificationError(f"[{label}] {name} liveUpdateCount={entry.get('liveUpdateCount')} < {min_updates}")
        if name in {"focus", "activeApp", "system.battery", "system.displaySleep"}:
            if entry.get("listenerCountWhileActive") != 1:
                raise VerificationError(f"[{label}] {name} listenerCountWhileActive != 1")
            if entry.get("listenerCountAfterTeardown") != 0:
                raise VerificationError(f"[{label}] {name} listenerCountAfterTeardown != 0")
            if entry.get("postTeardownDeliveryCount") != 0:
                raise VerificationError(f"[{label}] {name} postTeardownDeliveryCount != 0")
        if not entry.get("verified"):
            raise VerificationError(f"[{label}] {name} verified is false")

    perms = report.get("permissionsAndErrors", {})
    for key in (
        "stayAwakePermissionDeniedHandled",
        "transientServiceErrorHandled",
        "recoveredAfterPermissionGrant",
    ):
        if not perms.get(key):
            raise VerificationError(f"[{label}] permissionsAndErrors.{key} is false")

    sr = report.get("settingsAndRestoration", {})
    for key in (
        "invalidDraftRejected",
        "validDraftSaved",
        "persistedKeysMatchBackupSchema",
        "hotSwapStateRestored",
    ):
        if not sr.get(key):
            raise VerificationError(f"[{label}] settingsAndRestoration.{key} is false")

    captures = report.get("captures", [])
    if not captures:
        raise VerificationError(f"[{label}] captures list is empty")
    for cap in captures:
        if cap.get("cameraKeepoutClear") is False:
            raise VerificationError(f"[{label}] cameraKeepoutClear is false for {cap.get('fileName')}")


def check_freshness(
    reports_with_expected: list[tuple[str, dict[str, Any], str | None]],
) -> None:

    seen_run_ids: set[str] = set()
    for label, report, expected_run_id in reports_with_expected:
        run_id = report.get("runID")
        if not isinstance(run_id, str) or not run_id.strip():
            raise VerificationError(f"[{label}] missing or empty runID")
        if run_id in seen_run_ids:
            raise VerificationError(f"[{label}] duplicate/stale runID '{run_id}' reused across passes")
        seen_run_ids.add(run_id)
        if expected_run_id is not None and run_id != expected_run_id:
            raise VerificationError(
                f"[{label}] stale report detected: runID='{run_id}' != expected '{expected_run_id}'"
            )


def validate_reports(
    *,
    cold: dict[str, Any],
    restart: dict[str, Any],
    missing: dict[str, Any],
    missing_exit: int,
    cold_run_id: str | None = None,
    restart_run_id: str | None = None,
    missing_run_id: str | None = None,
    flipped_setting: dict[str, Any] | None = None,
    flipped_setting_exit: int | None = None,
    flipped_setting_run_id: str | None = None,
    flipped_setting_field: str = "hapticsEnabled",
) -> str:

    freshness_targets: list[tuple[str, dict[str, Any], str | None]] = [
        ("cold", cold, cold_run_id),
        ("restart", restart, restart_run_id),
        ("missing-snapshot", missing, missing_run_id),
    ]
    if flipped_setting is not None:
        freshness_targets.append(("flipped-setting", flipped_setting, flipped_setting_run_id))
    check_freshness(freshness_targets)

    # 1. Cold pass checks
    if not cold.get("overallPassed"):
        raise VerificationError("[cold] overallPassed is false")
    check_unrelated_gates_passed(cold, "cold")

    cold_sr = cold.get("settingsAndRestoration", {})
    cold_pre = cold_sr.get("preActionSnapshot", {})
    cold_saved = cold_sr.get("savedSessionAtTeardown", {})
    check_snapshot_schema(cold_pre, "cold.preActionSnapshot")
    check_snapshot_schema(cold_saved, "cold.savedSessionAtTeardown")

    if cold_sr.get("restoredSettingsFromStorage"):
        raise VerificationError("[cold] restoredSettingsFromStorage should be false on clean state")
    if cold_sr.get("restoredSessionSnapshot"):
        raise VerificationError("[cold] restoredSessionSnapshot should be false on clean state")
    if cold_sr.get("missingSessionSnapshotDetected"):
        raise VerificationError("[cold] missingSessionSnapshotDetected should be false on clean state")
    if cold_sr.get("crossRestartStateRestored"):
        raise VerificationError("[cold] crossRestartStateRestored should be false on clean state")
    if cold_pre.get("pulseCount") != 0:
        raise VerificationError(f"[cold] expected preActionSnapshot.pulseCount == 0, got {cold_pre}")
    if cold_saved.get("pulseCount", 0) <= 0:
        raise VerificationError(f"[cold] expected savedSessionAtTeardown.pulseCount > 0, got {cold_saved}")

    # 2. Warm restart pass checks (must restore exact 10-field pre-action snapshot matching Pass 1 teardown)
    if not restart.get("overallPassed"):
        raise VerificationError("[restart] overallPassed is false")
    check_unrelated_gates_passed(restart, "restart")

    restart_sr = restart.get("settingsAndRestoration", {})
    restart_pre = restart_sr.get("preActionSnapshot", {})
    restart_saved = restart_sr.get("savedSessionAtTeardown", {})
    check_snapshot_schema(restart_pre, "restart.preActionSnapshot")
    check_snapshot_schema(restart_saved, "restart.savedSessionAtTeardown")

    if not restart_sr.get("restoredSettingsFromStorage"):
        raise VerificationError("[restart] restoredSettingsFromStorage is false")
    if not restart_sr.get("restoredSessionSnapshot"):
        raise VerificationError("[restart] restoredSessionSnapshot is false")
    if restart_sr.get("missingSessionSnapshotDetected"):
        raise VerificationError("[restart] missingSessionSnapshotDetected should be false")
    if not restart_sr.get("expectedRestorationChecked"):
        raise VerificationError("[restart] expectedRestorationChecked is false (missing --expect-restored-from?)")
    if not restart_sr.get("sessionRestorationMatchesExpected"):
        raise VerificationError("[restart] sessionRestorationMatchesExpected is false")
    if restart_sr.get("restorationMismatchFields"):
        raise VerificationError(
            f"[restart] expected empty restorationMismatchFields, got {restart_sr.get('restorationMismatchFields')}"
        )
    if not restart_sr.get("crossRestartStateRestored"):
        raise VerificationError("[restart] crossRestartStateRestored is false")
    if restart_pre != cold_saved:
        raise VerificationError(f"[restart] preActionSnapshot {restart_pre} != cold savedSessionAtTeardown {cold_saved}")
    if restart_sr.get("persistedPulseCountAfterRestore") != cold_saved.get("pulseCount"):
        raise VerificationError(
            f"[restart] persistedPulseCountAfterRestore={restart_sr.get('persistedPulseCountAfterRestore')} "
            f"!= cold saved pulseCount={cold_saved.get('pulseCount')}"
        )

    # 3. Missing-snapshot negative control checks:
    #    MUST exit with exact code 1, MUST fail ONLY because runtimeSnapshot is missing while every
    #    unrelated runtime/CA/capability/permission/keepout gate passes.
    if missing_exit != 1:
        raise VerificationError(
            f"[missing-snapshot] expected exact exit code 1, got {missing_exit} (crash or false pass rejected)"
        )
    if missing.get("overallPassed") is not False:
        raise VerificationError("[missing-snapshot] overallPassed must be false when runtimeSnapshot is missing")
    check_unrelated_gates_passed(missing, "missing-snapshot")

    missing_sr = missing.get("settingsAndRestoration", {})
    missing_pre = missing_sr.get("preActionSnapshot", {})
    check_snapshot_schema(missing_pre, "missing-snapshot.preActionSnapshot")

    if not missing_sr.get("restoredSettingsFromStorage"):
        raise VerificationError("[missing-snapshot] expected restoredSettingsFromStorage == true")
    if missing_sr.get("restoredSessionSnapshot"):
        raise VerificationError("[missing-snapshot] expected restoredSessionSnapshot == false")
    if not missing_sr.get("missingSessionSnapshotDetected"):
        raise VerificationError("[missing-snapshot] expected missingSessionSnapshotDetected == true")
    if missing_sr.get("crossRestartStateRestored"):
        raise VerificationError("[missing-snapshot] crossRestartStateRestored falsely reported true")
    if missing_pre.get("pulseCount") != 0:
        raise VerificationError(f"[missing-snapshot] expected preActionSnapshot.pulseCount == 0, got {missing_pre}")

    # 4. Optional flipped-setting negative control checks (e.g., hapticsEnabled flipped against --expect-restored-from)
    flipped_summary = ""
    if flipped_setting is not None:
        if flipped_setting_exit != 1:
            raise VerificationError(
                f"[flipped-setting] expected exact exit code 1, got {flipped_setting_exit}"
            )
        if flipped_setting.get("overallPassed") is not False:
            raise VerificationError("[flipped-setting] overallPassed must be false on settings drift")
        check_unrelated_gates_passed(flipped_setting, "flipped-setting")

        flip_sr = flipped_setting.get("settingsAndRestoration", {})
        if not flip_sr.get("expectedRestorationChecked"):
            raise VerificationError("[flipped-setting] expectedRestorationChecked is false")
        if flip_sr.get("missingSessionSnapshotDetected"):
            raise VerificationError("[flipped-setting] unexpected missingSessionSnapshotDetected")
        if flip_sr.get("sessionRestorationMatchesExpected"):
            raise VerificationError(
                f"[flipped-setting] sessionRestorationMatchesExpected falsely stayed true after flipping {flipped_setting_field}"
            )
        if flip_sr.get("crossRestartStateRestored"):
            raise VerificationError("[flipped-setting] crossRestartStateRestored falsely reported true on drift")
        mismatches = flip_sr.get("restorationMismatchFields", [])
        if flipped_setting_field not in mismatches:
            raise VerificationError(
                f"[flipped-setting] expected '{flipped_setting_field}' in restorationMismatchFields, got {mismatches}"
            )
        flipped_summary = f", flipped_setting_exit={flipped_setting_exit}, flipped_mismatch={mismatches}"

    return (
        "verify_reports PASSED: "
        f"cold_saved_pulses={cold_saved.get('pulseCount')}, "
        f"restart_pre_action_pulses={restart_pre.get('pulseCount')}, "
        f"missing_snapshot_exit={missing_exit}, "
        f"missing_snapshot_detected={missing_sr.get('missingSessionSnapshotDetected')}, "
        f"pill_retarget_from={restart['coreAnimationRuntime']['pillInterruptionVerdict'].get('replacementFromX')}, "
        f"pill_attached={restart['coreAnimationRuntime']['pillInterruptionVerdict'].get('attachedAnimationClass')}, "
        f"detach_direct={restart['coreAnimationRuntime'].get('activeKeysBeforeDetach')}->"
        f"{restart['coreAnimationRuntime'].get('activeKeysAfterDetachDirect')}, "
        f"mounted_deactivate_direct={restart['coreAnimationRuntime'].get('activeKeysBeforeMountedDeactivate')}->"
        f"{restart['coreAnimationRuntime'].get('activeKeysAfterMountedDeactivateDirect')}"
        f"{flipped_summary}"
    )


def run_self_tests(
    *,
    cold: dict[str, Any],
    restart: dict[str, Any],
    missing: dict[str, Any],
    flipped_setting: dict[str, Any] | None = None,
) -> None:

    """Negative controls proving verify_reports rejects crash exits, stale runIDs, and unrelated failures."""

    def expect_rejected(name: str, fn: Any) -> None:
        try:
            fn()
        except VerificationError:
            return
        raise VerificationError(f"Self-test FAILED: verifier unexpectedly accepted negative control '{name}'")

    # 1. Crash exit code (134 SIGABRT) must be rejected.
    expect_rejected(
        "missing-snapshot-exit-134",
        lambda: validate_reports(cold=cold, restart=restart, missing=missing, missing_exit=134),
    )

    # 2. Zero exit code on missing-snapshot must be rejected.
    expect_rejected(
        "missing-snapshot-exit-0",
        lambda: validate_reports(cold=cold, restart=restart, missing=missing, missing_exit=0),
    )

    # 3. Stale report with mismatched expected runID must be rejected.
    expect_rejected(
        "stale-run-id",
        lambda: validate_reports(
            cold=cold,
            restart=restart,
            missing=missing,
            missing_exit=1,
            missing_run_id="definitely-different-run-id",
        ),
    )

    # 4. Reused/duplicate runID across two passes must be rejected.
    dup_missing = copy.deepcopy(missing)
    dup_missing["runID"] = cold["runID"]
    expect_rejected(
        "duplicate-run-id",
        lambda: validate_reports(cold=cold, restart=restart, missing=dup_missing, missing_exit=1),
    )

    # 5. Missing-snapshot report failing due to an unrelated gate (CA failure) must be rejected.
    ca_broken_missing = copy.deepcopy(missing)
    ca_broken_missing["coreAnimationRuntime"]["allChecksPassed"] = False
    expect_rejected(
        "missing-snapshot-unrelated-ca-failure",
        lambda: validate_reports(cold=cold, restart=restart, missing=ca_broken_missing, missing_exit=1),
    )

    # 6. Restart report with flipped hapticsEnabled in preActionSnapshot must be rejected.
    drifted_restart = copy.deepcopy(restart)
    drifted_restart["settingsAndRestoration"]["preActionSnapshot"]["hapticsEnabled"] = (
        not drifted_restart["settingsAndRestoration"]["preActionSnapshot"]["hapticsEnabled"]
    )
    expect_rejected(
        "restart-haptics-drift",
        lambda: validate_reports(cold=cold, restart=drifted_restart, missing=missing, missing_exit=1),
    )

    # 7. Missing attachedAnimationClass on pill interruption verdict must be rejected.
    unattached_restart = copy.deepcopy(restart)
    unattached_restart["coreAnimationRuntime"]["pillInterruptionVerdict"]["attachedAnimationClass"] = None
    expect_rejected(
        "missing-attached-ca-animation",
        lambda: validate_reports(cold=cold, restart=unattached_restart, missing=missing, missing_exit=1),
    )

    if flipped_setting is not None:
        expect_rejected(
            "flipped-setting-exit-134",
            lambda: validate_reports(
                cold=cold,
                restart=restart,
                missing=missing,
                missing_exit=1,
                flipped_setting=flipped_setting,
                flipped_setting_exit=134,
            ),
        )

    print("verify_reports self-tests PASSED (negative controls rejected exit=134, exit=0, stale/duplicate runID, unrelated CA failure, haptics drift, missing attached animation)")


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
        help="Process exit code observed from the missing-snapshot negative control run (must be 1).",
    )
    parser.add_argument("--cold-run-id", type=str, default=None, help="Expected fresh runID for Pass 1.")
    parser.add_argument("--restart-run-id", type=str, default=None, help="Expected fresh runID for Pass 2.")
    parser.add_argument("--missing-run-id", type=str, default=None, help="Expected fresh runID for Pass 3.")
    parser.add_argument(
        "--flipped-setting",
        type=Path,
        default=None,
        help="Optional Pass 4 (negative control with one setting field flipped) JSON report.",
    )
    parser.add_argument(
        "--flipped-setting-exit",
        type=int,
        default=None,
        help="Process exit code observed from the flipped-setting negative control run (must be 1).",
    )
    parser.add_argument("--flipped-setting-run-id", type=str, default=None, help="Expected fresh runID for Pass 4.")
    parser.add_argument(
        "--flipped-setting-field",
        type=str,
        default="hapticsEnabled",
        help="Setting field name mutated in Pass 4.",
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Also run negative self-tests against the validator using mutated copies of the loaded reports.",
    )
    args = parser.parse_args()

    try:
        cold = load_json(args.cold)
        restart = load_json(args.restart)
        missing = load_json(args.missing_snapshot)
        flipped = load_json(args.flipped_setting) if args.flipped_setting is not None else None

        summary = validate_reports(
            cold=cold,
            restart=restart,
            missing=missing,
            missing_exit=args.missing_snapshot_exit,
            cold_run_id=args.cold_run_id,
            restart_run_id=args.restart_run_id,
            missing_run_id=args.missing_run_id,
            flipped_setting=flipped,
            flipped_setting_exit=args.flipped_setting_exit,
            flipped_setting_run_id=args.flipped_setting_run_id,
            flipped_setting_field=args.flipped_setting_field,
        )
        print(summary)

        if args.self_test:
            run_self_tests(cold=cold, restart=restart, missing=missing, flipped_setting=flipped)

    except VerificationError as exc:
        print(f"VERIFY_REPORTS ERROR: {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
