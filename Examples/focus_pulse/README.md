# FocusPulse — Standalone `MacHooSDK` Sample & Native Harness

`FocusPulse` is a self-contained macOS 14+ SwiftPM developer fixture built exclusively against the public [`MacHooSDK`](https://github.com/unagys/MacHooSDK) package (`v2.1.0`, revision `a71cbfa8fca9f6480acd3775133ffd202366b12d`). It requires **zero private host source**, **zero third-party dependencies**, and **zero private Apple SPIs**.

## Ownership Split (Extension vs. Generic Harness)

The package intentionally separates feature code from the standalone simulated host so the exact same `FocusPulseExtension` UI, Core Animation layers, state, service client, and `SettingsPage` can move across preview hosts without a rewrite:

| Target | Product Type | Owns |
| --- | --- | --- |
| `FocusPulseExtension` | Dynamic library (`.library(type: .dynamic)`) | `FocusPulsePlugin` (`MacHooPlugin`), shared `@Observable` `FocusPulseState`, validated `FocusPulseSettings` + native `SettingsPage`, push-only `FocusPulseServiceClient` (`MacHooSignal` / `MacHooSubscription`), SwiftUI views (`FocusPulseCompactLeadingView`, `FocusPulseCompactTrailingView`, `FocusPulseBannerView`, `FocusPulseCardView`, `FocusPulseMeterControl`), and explicit Core Animation layer views (`FocusPulseRingLayerView`, `FocusPulseCadencePillLayerView`, `FocusPulseMeterBarLayerView`). |
| `FocusPulseHarness` | Executable (`.executable`) | Generic standalone shell chrome (`HarnessShellChromeView` for Dynamic Island & Hardware Notch with camera/notch guides), `HarnessHostController` (`MacHooRegistry` + `MockHostCapabilities` + simulated permission/fault gates + optional file-backed `PluginStorage`), native AppKit/Core Animation capture & live `NSPanel` runtime probe (`HarnessNativeCapture`), and machine-readable JSON reporting (`HarnessVerificationReport`). Contains **no hardcoded `FocusPulse` UI**. |
| `FocusPulseTests` | Test target (Swift Testing) | Scoped tests covering extension lifecycle, initial snapshot + push updates, teardown cancellation, camera-cutout clearance, Settings validation & persistence/restoration, permission/error simulation, single-SDK runtime identity, and explicit Core Animation layer gating. |

## Requirements

- macOS 14.0+
- Swift 6.0+ (verified on Apple Swift 6.4.4 / macOS 27.3 SDK, compatible with both full Xcode and CommandLineTools-only setups)
- Public network/cache access to `https://github.com/unagys/MacHooSDK.git` (or an explicit `MACHOO_LOCAL_SDK` override)

## Clean-Checkout Quickstart (Public Dependencies Only)

You can copy `Examples/focus_pulse/` into any clean directory outside this repository — it resolves `MacHooSDK` strictly from the pinned public Git URL in `Package.swift` and `Package.resolved`:

```zsh
# 1. Start from a clean standalone copy (no private host source needed)
cd /path/to/focus_pulse
unset MACHOO_LOCAL_SDK

# 2. Build the dynamic extension library and standalone harness executable
swift build --product FocusPulseExtension
swift build --product FocusPulseHarness

# 3. Run scoped tests (6 suites)
swift test --filter FocusPulseTests

# 4. Run interactive standalone Harness preview window (Extension views + SettingsPage + simulated host controls)
swift run FocusPulseHarness

# 5. Run automated verification (offscreen fixtures + live visible-window Core Animation probe + JSON report)
swift run FocusPulseHarness -- --verify \
  --shots /tmp/focus-pulse-out/shots \
  --report /tmp/focus-pulse-out/report.json \
  --state-file /tmp/focus-pulse-out/state.json

# Or run the full reproducible 4-pass verification wrapper
# (build, otool -L, tests, cold + warm --expect-restored-from + missing-snapshot + flipped-setting negative controls + validator self-tests):
./scripts/verify.sh --out /tmp/focus-pulse-verify
```

### SDK Dependency Pin & Local Override

- **Default public pin:** `Package.swift` pins `https://github.com/unagys/MacHooSDK.git` at `exact: "2.1.0"`, and `Package.resolved` locks commit `a71cbfa8fca9f6480acd3775133ffd202366b12d`.
- **Explicit local override (opt-in only):** set `MACHOO_LOCAL_SDK=/path/to/MacHooSDK` to test against a local SDK checkout without editing `Package.swift`. Never relied on implicitly.

```zsh
MACHOO_LOCAL_SDK=/path/to/MacHooSDK swift build --product FocusPulseHarness
MACHOO_LOCAL_SDK=/path/to/MacHooSDK swift run FocusPulseHarness -- --print-identity
```

## Explicit Core Animation Contract (`focus_pulse.motion.swift`)

SwiftUI handles composition, accessibility, and `@Observable` state; **all custom control motion** runs on native `CALayer` / `CAShapeLayer` instances inside AppKit `NSViewRepresentable` views (`QuartzCore`) with explicit named keys and zero `.repeatForever`, `Timer`, `CADisplayLink`, or per-frame SwiftUI updates:

| Layer | Key Path | Animation Class | Explicit Key | Policy & Interruption |
| --- | --- | --- | --- | --- |
| `ring.progress` (`CAShapeLayer`) | `strokeEnd` | `CASpringAnimation` | `focusPulse.ring.strokeEnd.spring` | Retargets from `presentation()?.strokeEnd`; 120 Hz normal / 60 Hz Low Power |
| `ring.beat` (`CALayer`) | `transform.scale` | `CAKeyframeAnimation` | `focusPulse.ring.beat.keyframe` | Finite `[1.0, 1.14, 0.97, 1.0]` beat; retargets from live presentation scale |
| `cadence.pill` (`CALayer`) | `position.x`, `bounds.size.width` | `CASpringAnimation` | `focusPulse.cadence.pill.positionX.spring`, `focusPulse.cadence.pill.width.spring` | Slides behind native accessible SwiftUI buttons; retargets mid-flight from `presentation()` |
| `meter.fill` (`CALayer`) | `transform.scale.x` | `CASpringAnimation` | `focusPulse.meter.fill.scaleX.spring` | Leading-edge anchor (`0.0, 0.5`); retargets from live `presentation()?.transform.m11` |
| Reduce Motion crossfade | `opacity` | `CABasicAnimation` | `focusPulse.reduced.opacity` | Suppresses every spatial key (`FocusPulseAnimationKey.spatialKeys`); exact model settle |

Gating verified in both unit tests (`FocusPulseMotionTests`, `FocusPulseVerificationTests`) and live visible-window runtime (`FocusPulseHarness --verify`):
- **Reduce Motion:** immediately cancels in-flight spatial keys across all three layer views when toggled mid-flight (even without a preceding cancel or target change), suppresses spatial keys on new interactions, and emits only `focusPulse.reduced.opacity` while preserving exact model state.
- **Low Power Mode:** clamps `CAAnimation.preferredFrameRateRange` from `60...120 Hz` down to `30...60 Hz`.
- **Interruption verification:** uses a dedicated no-I/O bounded live presentation check to catch `cadence.pill` strictly mid-flight (never near settled/overshot model), isolates strictly new `cadence.pill` `position.x` `CASpringAnimation` events, and verifies both the recorded event and the actual live attached `CASpringAnimation` (`fromValue`/`toValue`) against live presentation and requested destination.
- **Display Sleep / Hidden / Window Detach / Mounted Teardown:** cancels all active `CAAnimation`s immediately (`removeAllAnimations()`), suppresses new spatial animations while asleep or inactive, and verifies cleanup via direct strong host references on both window detach and mounted `deactivate()`.

## Edit, Rebuild, and Rerun Workflow

To verify isolated extension iteration without rebuilding `MacHooSDK`:

1. Capture a baseline run:
   ```zsh
   ./scripts/verify.sh --out /tmp/fp-before
   ```
2. Edit only files under `Sources/FocusPulseExtension/` (for example, update `FocusPulseSettings.default.accentHex`, `FocusPulseBuildIdentity.current`, button label in `focus_pulse.views.swift`, and pulse increment behavior in `focus_pulse.extension.swift`).
3. Rebuild and rerun:
   ```zsh
   swift build --product FocusPulseExtension
   swift build --product FocusPulseHarness
   swift run FocusPulseHarness -- --verify \
     --shots /tmp/fp-after/shots \
     --report /tmp/fp-after/report.json \
     --state-file /tmp/fp-after/state.json
   ```
4. Compare `buildIdentity` (`controlVariantLabel`, `controlRevision`, `defaultAccentHex`, `executableSHA256`), `captures[*].sha256`, and the rendered PNGs in `/tmp/fp-before/shots/` vs. `/tmp/fp-after/shots/`. In incremental builds, `MacHooUI.o`, `MacHooSDK.o`, and `MacHooSDKTesting.o` remain untouched while only `FocusPulseExtension` and `FocusPulseHarness` rebuild (~1–2 s).

## Linkage & Single-SDK-Identity Check

Because `MacHooSDK` `v2.1.0` exposes automatic (static) library products (`MacHooUI`, `MacHooSDK`, `MacHooSDKTesting`), dynamically loading `libFocusPulseExtension.dylib` inside a host executable that also links static `MacHooSDK` would create two copies of `MacHooSDK` type metadata and globals in one process.

`FocusPulse` prevents duplicate SDK identity in `FocusPulseHarness` by linking the `FocusPulseExtension` target directly inside the package graph while still building `libFocusPulseExtension.dylib` as a standalone `.dynamic` product:

```zsh
BIN_DIR="$(swift build --show-bin-path)"
otool -L "$BIN_DIR/libFocusPulseExtension.dylib"
otool -L "$BIN_DIR/FocusPulseHarness"
"$BIN_DIR/FocusPulseHarness" --print-identity
```

`FocusPulseHarness --print-identity` and `--verify` inspect `_dyld_image_count()`, `dladdr`, `DefaultHostCapabilities.noop` pointer addresses, `ObjectIdentifier` witnesses across `FocusPulseExtension` and `FocusPulseHarness`, and `EnvironmentValues.macHooEnvironment` round-tripping (`linkage.singleSDKIdentityVerified == true`).

## Testing, Permissions, Errors & State Restoration

- **Scoped tests (`swift test --filter FocusPulseTests`):**
  - `FocusPulseTests`: initial snapshot ingestion, live push updates via `MacHooSignal`, Low Power auto-pause, action feedback, compact Dynamic Island camera-keepout assertion (`MacHooSnapshotRenderer.assertCameraKeepoutClearance`), and teardown cancellation (`listenerCount == 0` on all 4 signals + zero post-teardown deliveries + stay-awake release).
  - `FocusPulseSettingsTests`: field & cross-field validation (`sessionLabel`, `targetMinutes`, `cooldownMinutes < targetMinutes`, 6-digit `accentHex`), storage protection on rejected drafts, disabled/write-failure handling for Apply and Reset without losing user drafts, `PluginBackupSchema` parity, corruption recovery, native `SettingsPage.makeView()`, and state restoration across `disable`/`enable` and `PluginTestHarness.hotSwap`.
  - `FocusPulseHarnessContractTests`: simulated permission denial (`.denied`), transient capability errors (`.error`), recovery via `"recover"`, and single-SDK runtime identity verification.
  - `FocusPulseMotionTests`: `CASpringAnimation` / `CAKeyframeAnimation` / `CABasicAnimation` factory contracts, live `CALayer` / `CAShapeLayer` key attachment, mid-flight Reduce Motion spatial cancellation without a prior cancel, Low Power Mode 60 Hz clamping, Display Sleep, explicit cancellation, and direct-reference window-detach cleanup.
  - `FocusPulseLifecycleRegressionTests`: suspended stay-awake acquisition compensated against its original provider on deactivation, FIFO serialization preventing stale cleanup from releasing a newer session's assertion, denied stay-awake rejection across hot swap and re-enable, and disabled Settings Apply rejection.
  - `FocusPulseVerificationTests`: negative controls for missing `runtimeSnapshot` with intact preferences, per-signal delivery measurement and dropped-callback detection, strict `FocusPulseMotionEvaluator.evaluatePillInterruption` checks, and separate mounted `deactivate()` vs. direct-reference window detach verification.
- **Cross-restart state restoration & negative controls:** `./scripts/verify.sh` runs four passes with fresh per-pass `--run-id` tokens validated by `scripts/verify_reports.py --self-test`:
  1. Cold start (`report_cold.json`) with clean storage (`restoredSettingsFromStorage == false`, `restoredSessionSnapshot == false`, `preActionSnapshot.pulseCount == 0`).
  2. Warm restart (`report_restart.json`) with `--expect-restored-from report_cold.json`, asserting all 10 `preActionSnapshot` fields (`pulseCount`, `phase`, runtime `cadence`, `sessionLabel`, `targetMinutes`, `cooldownMinutes`, `settingsCadence`, `autoPauseOnLowPower`, `hapticsEnabled`, `accentHex`) match Pass 1's `savedSessionAtTeardown` before any new action runs.
  3. Missing-snapshot negative control (`report_missing_snapshot.json`): copies `harness_state.json`, removes only `runtimeSnapshot` while keeping stored preferences intact, and asserts `FocusPulseHarness` exits with exact code `1`, `overallPassed == false`, `missingSessionSnapshotDetected == true`, `crossRestartStateRestored == false`, `preActionSnapshot.pulseCount == 0`, and every unrelated runtime/CA/capability gate still passes.
  4. Flipped-setting negative control (`report_flipped_setting.json`): flips `hapticsEnabled` in a state copy against `--expect-restored-from report_restart.json` and asserts exact exit code `1`, `sessionRestorationMatchesExpected == false`, and `"hapticsEnabled"` in `restorationMismatchFields` while all unrelated gates pass.

## Evidence Boundaries (Simulated vs. Live Host)

Every `HarnessVerificationReport` (`schemaVersion: 4`) explicitly tags its evidence tiers:
- **Deterministic unit tests (`swift test`):** in-process `MockHostCapabilities` + `PluginTestHarness` + AppKit `CALayer` tests.
- **Offscreen native fixtures (`category: "offscreen_fixture"`):** 2× Retina `NSHostingView` captures of `FocusPulseExtension` views inside `HarnessShellChromeView` and `SettingsPage`, with `MacHooSnapshotRenderer.isCameraKeepoutClear` verified on clean Dynamic Island renders.
- **Live visible-window Core Animation runtime (`category: "live_window_runtime"`):** non-activating `NSPanel` visible in WindowServer sampling real `CALayer.presentation()` interpolation, mid-flight retargeting, cancellation, Low Power clamping, Display Sleep, Reduce Motion, and teardown cleanup.
- **Not proven here:** private host integration, dynamic bundle loading into an external host process, or production signing/runtime trust (deferred to later phases).
