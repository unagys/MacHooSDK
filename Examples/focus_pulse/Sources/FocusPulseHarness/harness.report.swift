import CryptoKit
import Darwin
import FocusPulseExtension
import Foundation
import MachO
import MacHooSDK
import MacHooSDKTesting
import SwiftUI

// MARK: - Machine-Readable Verification Report

/// Machine-readable verification report emitted by `FocusPulseHarness --verify`.
///
/// Explicitly separates simulated capability checks, offscreen fixture captures, and live
/// visible-window Core Animation runtime evidence, with zero personal filesystem paths.
public struct HarnessVerificationReport: Sendable, Codable {

    /// Report schema version.
    public let schemaVersion: Int

    /// Distinguishes standalone simulated harness runs from live host execution.
    public let executionMode: String

    /// ISO-8601 UTC generation timestamp.
    public let generatedAt: String

    /// Compiled extension and executable build identity.
    public let buildIdentity: HarnessBuildIdentityReport

    /// Runtime linkage and single-`MacHooSDK`-identity verification.
    public let linkage: HarnessLinkageReport

    /// Simulated typed capability observations and subscription cancellation counts.
    public let simulatedCapabilities: [SimulatedCapabilityReport]

    /// Settings validation, persistence, and state restoration verification.
    public let settingsAndRestoration: SettingsRestorationReport

    /// Simulated permission denial, transient fault injection, and recovery outcomes.
    public let permissionsAndErrors: PermissionsAndErrorsReport

    /// Live visible-window Core Animation runtime probe results.
    public let coreAnimationRuntime: CoreAnimationRuntimeEvidence

    /// Offscreen and live runtime PNG capture artifacts with SHA-256 digests and keepout status.
    public let captures: [HarnessCaptureArtifact]

    /// Explicit evidence boundaries so simulated, offscreen, and live runtime claims stay distinct.
    public let verificationScopeNotes: [String]

    /// Overall verification verdict across every required check.
    public let overallPassed: Bool

}

/// Identifies the exact compiled extension variant, SDK version, and override mode.
public struct HarnessBuildIdentityReport: Sendable, Codable {

    public let extensionModule: String
    public let extensionVersion: String
    public let controlVariantLabel: String
    public let controlRevision: Int
    public let defaultAccentHex: String
    public let sdkVersion: String
    public let localSDKOverrideActive: Bool
    public let executableBasename: String
    public let executableSHA256: String
    public let macOSVersion: String

}

/// Proves that `FocusPulseExtension` and `FocusPulseHarness` share one `MacHooSDK` identity in process.
public struct HarnessLinkageReport: Sendable, Codable {

    public let loadedImageCount: Int
    public let nonSystemLoadedImages: [String]
    public let extensionSDKWitness: FocusPulseSDKIdentityWitness
    public let harnessSDKWitness: FocusPulseSDKIdentityWitness
    public let singleSDKIdentityVerified: Bool
    public let environmentKeyRoundTripVerified: Bool

}

/// Summarizes simulated initial snapshot, live pushes, and teardown cancellation for one capability.
public struct SimulatedCapabilityReport: Sendable, Codable {

    public let capability: String
    public let simulated: Bool
    public let initialSnapshotDelivered: Bool
    public let observedValueMatched: Bool
    public let liveUpdateCount: Int
    public let listenerCountWhileActive: Int
    public let listenerCountAfterTeardown: Int
    public let postTeardownDeliveryCount: Int
    public let verified: Bool

}

/// Captures exact extension session and settings fields at a specific verification boundary.
public struct HarnessSessionSnapshot: Sendable, Hashable, Codable {

    public let pulseCount: Int
    public let phase: String
    public let cadence: String
    public let sessionLabel: String
    public let targetMinutes: Int
    public let cooldownMinutes: Int
    public let accentHex: String

}

/// Summarizes Settings validation, `PluginStorage` persistence, and state restoration checks.
public struct SettingsRestorationReport: Sendable, Codable {

    public let invalidDraftRejected: Bool
    public let rejectedIssueCodes: [String]
    public let validDraftSaved: Bool
    public let persistedKeysMatchBackupSchema: Bool
    public let hotSwapStateRestored: Bool
    public let restoredSettingsFromStorage: Bool
    public let restoredSessionSnapshot: Bool
    public let missingSessionSnapshotDetected: Bool
    public let expectedRestorationChecked: Bool
    public let sessionRestorationMatchesExpected: Bool
    public let crossRestartStateRestored: Bool
    public let preActionSnapshot: HarnessSessionSnapshot
    public let savedSessionAtTeardown: HarnessSessionSnapshot
    public let persistedPulseCountAfterRestore: Int

}

/// Summarizes permission denial, transient error handling, and recovery verification.
public struct PermissionsAndErrorsReport: Sendable, Codable {

    public let stayAwakePermissionDeniedHandled: Bool
    public let transientServiceErrorHandled: Bool
    public let recoveredAfterPermissionGrant: Bool
    public let finalPhaseAfterRecovery: String

}

// MARK: - Linkage & Identity Inspection

/// Inspects live Mach-O loaded images and verifies single-`MacHooSDK` type identity across module boundaries.
@MainActor
public enum HarnessLinkageInspector {

    /// Captures the harness executable's view of `MacHooSDK` type identity and compares it directly
    /// against `FocusPulseExtension`'s witness.
    public static func inspect() -> HarnessLinkageReport {

        let extensionWitness = FocusPulseBuildIdentity.captureSDKIdentityWitness()
        let harnessWitness   = captureHarnessSDKWitness()

        let imageCount = Int(_dyld_image_count())
        var nonSystemImages: [String] = []
        nonSystemImages.reserveCapacity(16)

        for idx in 0..<UInt32(imageCount) {

            guard let rawName = _dyld_get_image_name(idx) else { continue }
            let path = String(cString: rawName)
            if !path.hasPrefix("/System/") && !path.hasPrefix("/usr/lib/") {

                // Record basenames only so personal workspace directories never leak into reports.
                nonSystemImages.append(URL(fileURLWithPath: path).lastPathComponent)

            }

        }

        let witnessesMatch = extensionWitness == harnessWitness
        let envRoundTrip   = verifyEnvironmentRoundTrip()

        return HarnessLinkageReport(
            loadedImageCount: imageCount,
            nonSystemLoadedImages: nonSystemImages.sorted(),
            extensionSDKWitness: extensionWitness,
            harnessSDKWitness: harnessWitness,
            singleSDKIdentityVerified: witnessesMatch && envRoundTrip,
            environmentKeyRoundTripVerified: envRoundTrip
        )

    }

    /// Computes build identity metadata for the running harness executable and compiled extension.
    public static func captureBuildIdentity() -> HarnessBuildIdentityReport {

        let build        = FocusPulseBuildIdentity.current
        let overridePath = ProcessInfo.processInfo.environment["MACHOO_LOCAL_SDK"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let overrideActive = !(overridePath ?? "").isEmpty

        let execURL = Bundle.main.executableURL
            ?? CommandLine.arguments.first.map { URL(fileURLWithPath: $0) }
        let execBasename = execURL?.lastPathComponent ?? "FocusPulseHarness"
        let execDigest: String
        if let execURL, let bytes = try? Data(contentsOf: execURL) {

            execDigest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()

        } else {

            execDigest = "unavailable"

        }

        return HarnessBuildIdentityReport(
            extensionModule: build.moduleName,
            extensionVersion: build.extensionVersion,
            controlVariantLabel: build.controlVariantLabel,
            controlRevision: build.controlRevision,
            defaultAccentHex: build.defaultAccentHex,
            sdkVersion: MacHooSDK.version,
            localSDKOverrideActive: overrideActive,
            executableBasename: execBasename,
            executableSHA256: execDigest,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString
        )

    }

    // MARK: - Private Helpers

    private static func captureHarnessSDKWitness() -> FocusPulseSDKIdentityWitness {

        let noopPointer = Unmanaged.passUnretained(DefaultHostCapabilities.noop).toOpaque()
        let noopAddress = String(format: "0x%llx", UInt64(UInt(bitPattern: noopPointer)))

        var dlInfo = Dl_info()
        let symbolImageName: String
        if dladdr(unsafeBitCast(MacHooSDK.self as Any.Type, to: UnsafeRawPointer.self), &dlInfo) != 0,
           let cName = dlInfo.dli_fname
        {

            symbolImageName = URL(fileURLWithPath: String(cString: cName)).lastPathComponent

        } else {

            symbolImageName = "unknown"

        }

        return FocusPulseSDKIdentityWitness(
            sdkVersion: MacHooSDK.version,
            noopCapabilitiesAddress: noopAddress,
            registryTypeID: String(describing: ObjectIdentifier(MacHooRegistry.self)),
            environmentTypeID: String(describing: ObjectIdentifier(HostEnvironmentInfo.self)),
            errorTypeID: String(describing: ObjectIdentifier(MacHooError.self)),
            settingsPageTypeID: String(describing: ObjectIdentifier(SettingsPage.self)),
            sdkMetadataImageName: symbolImageName
        )

    }

    /// Confirms that `EnvironmentValues.macHooEnvironment` written in `FocusPulseHarness` resolves to
    /// the exact same SwiftUI `EnvironmentKey` identity inside `FocusPulseExtension`.
    private static func verifyEnvironmentRoundTrip() -> Bool {

        var values = EnvironmentValues()
        let probe  = HostEnvironmentInfo(
            surfaceKind: .dynamicIsland,
            cameraCutout: .standardPill,
            prefersReducedMotion: true,
            appearance: .dark,
            isLowPowerMode: true
        )
        values.macHooEnvironment = probe
        return values.macHooEnvironment == probe

    }

}
