import AppKit
import CoreGraphics
import CryptoKit
import FocusPulseExtension
import Foundation
import ImageIO
import MacHooSDK
import MacHooSDKTesting
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Capture Metadata

/// Describes a single rendered native PNG artifact produced by `FocusPulseHarness`.
public struct HarnessCaptureArtifact: Sendable, Hashable, Codable {

    /// Output filename relative to the captures directory.
    public let fileName: String

    /// Verification tier producing this image (`"offscreen_fixture"` or `"live_window_runtime"`).
    public let category: String

    /// Simulated display surface (`"dynamicIsland"`, `"hardwareNotch"`, or `"settingsWindow"`).
    public let surfaceKind: String

    /// Presentation tier (`"compact"`, `"banner"`, `"expanded"`, or `"settings"`).
    public let tier: String

    /// Image width in physical pixels.
    public let pixelWidth: Int

    /// Image height in physical pixels.
    public let pixelHeight: Int

    /// Backing scale factor used when rasterizing.
    public let scale: Double

    /// Hex-encoded SHA-256 digest of the written PNG file.
    public let sha256: String

    /// Result of `MacHooSnapshotRenderer.isCameraKeepoutClear(...)` when applicable, or `nil`.
    public let cameraKeepoutClear: Bool?

    /// Explicitly marks fixture captures as simulated rather than physical-hardware captures.
    public let isFixture: Bool

}

// MARK: - Shell Chrome Wrapper (Generic Host Shell Only)

/// Generic standalone shell wrapper used by `FocusPulseHarness` to frame an extension's own views
/// with Dynamic Island or Hardware Notch geometry guides. Contains zero hardcoded extension UI.
public struct HarnessShellChromeView<Content: View>: View {

    let surfaceKind: NotchSurfaceKind
    let tier: NotchPresentationTier
    let showGeometryGuide: Bool
    let showShellStroke: Bool
    let prefersReducedMotion: Bool
    let isLowPowerMode: Bool
    let content: () -> Content

    /// Creates a generic shell chrome frame wrapping `content`.
    public init(
        surfaceKind: NotchSurfaceKind,
        tier: NotchPresentationTier,
        showGeometryGuide: Bool,
        showShellStroke: Bool = true,
        prefersReducedMotion: Bool,
        isLowPowerMode: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {

        self.surfaceKind          = surfaceKind
        self.tier                 = tier
        self.showGeometryGuide    = showGeometryGuide
        self.showShellStroke      = showShellStroke
        self.prefersReducedMotion = prefersReducedMotion
        self.isLowPowerMode       = isLowPowerMode
        self.content              = content

    }

    /// Logical shell dimensions in points matching the simulated surface and tier.
    public static func shellSize(surfaceKind: NotchSurfaceKind, tier: NotchPresentationTier) -> CGSize {

        switch (surfaceKind, tier) {
        case (.dynamicIsland, .compact):  CGSize(width: 240, height: 38)
        case (.dynamicIsland, .banner):   CGSize(width: 408, height: 84)
        case (.dynamicIsland, .expanded): CGSize(width: 420, height: 214)
        case (_, .compact):               CGSize(width: 280, height: 36)
        case (_, .banner):                CGSize(width: 432, height: 96)
        case (_, .expanded):              CGSize(width: 440, height: 238)
        }

    }

    private var cornerRadius: CGFloat {

        switch (surfaceKind, tier) {
        case (.dynamicIsland, .compact):  19
        case (.dynamicIsland, .banner):   42
        case (.dynamicIsland, .expanded): 32
        case (_, .compact):               12
        case (_, .banner):                24
        case (_, .expanded):              26
        }

    }

    private var cutout: CameraCutoutMetrics {

        surfaceKind == .dynamicIsland ? .standardPill : .none

    }

    public var body: some View {

        let size = Self.shellSize(surfaceKind: surfaceKind, tier: tier)
        let env  = HostEnvironmentInfo(
            surfaceKind: surfaceKind,
            cameraCutout: cutout,
            prefersReducedMotion: prefersReducedMotion,
            appearance: .dark,
            isLowPowerMode: isLowPowerMode
        )

        ZStack(alignment: .top) {

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.black)
                .overlay {
                    if showShellStroke {

                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)

                    }
                }

            content()
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            if showGeometryGuide {

                geometryGuideOverlay

            }

        }
        .frame(width: size.width, height: size.height)
        .environment(\.macHooEnvironment, env)
        .environment(\.colorScheme, .dark)

    }

    @ViewBuilder
    private var geometryGuideOverlay: some View {

        if surfaceKind == .dynamicIsland {

            ZStack {

                Capsule(style: .circular)
                    .fill(Color.orange.opacity(0.18))
                    .overlay(Capsule(style: .circular).stroke(Color.orange.opacity(0.90), lineWidth: 0.75))
                    .frame(width: cutout.width, height: cutout.height)

                Capsule(style: .circular)
                    .stroke(Color.orange.opacity(0.85), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2]))
                    .frame(width: cutout.keepoutWidth, height: cutout.height)

            }
            .padding(.top, cutout.topInset)
            .allowsHitTesting(false)

        } else {

            // Fixed top-center hardware-notch camera housing outline guide (fixture overlay).
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 10,
                bottomTrailingRadius: 10,
                topTrailingRadius: 0,
                style: .continuous
            )
            .stroke(Color.orange.opacity(0.82), style: StrokeStyle(lineWidth: 0.85, dash: [4, 2.5]))
            .frame(width: 185, height: 32)
            .allowsHitTesting(false)

        }

    }

}

// MARK: - Live Core Animation Runtime Probe Report

/// Records a timestamped `presentation()` vs. model sample captured during live Core Animation flight.
public struct LivePresentationSample: Sendable, Hashable, Codable {

    /// Elapsed milliseconds since the triggering interaction.
    public let elapsedMilliseconds: Int

    /// Layer snapshots captured from every mounted `FocusPulse` layer host.
    public let layers: [FocusPulseLayerSnapshot]

}

/// Summarizes live visible-window Core Animation verification executed inside `FocusPulseHarness`.
public struct CoreAnimationRuntimeEvidence: Sendable, Hashable, Codable {

    /// Indicates whether the verification `NSPanel` was ordered visible in the WindowServer.
    public let windowWasVisible: Bool

    /// Explicit `CAAnimation` keys observed attached to live `CALayer` / `CAShapeLayer` instances.
    public let observedAnimationKeys: [String]

    /// Timestamped model and `presentation()` samples taken across start, mid-flight, and settle.
    public let presentationSamples: [LivePresentationSample]

    /// Proves that `presentation()` values actually changed to strictly intermediate values mid-flight.
    public let presentationMovedMidFlight: Bool

    /// Proves that a mid-flight interruption retargeted the cadence pill from its live `presentation()` value.
    public let interruptionRetargetedFromPresentation: Bool

    /// Structured cadence-pill-only interruption verdict excluding unrelated layers and stale model starts.
    public let pillInterruptionVerdict: FocusPulsePillInterruptionVerdict

    /// Proves that explicit cancellation removed all animation keys while keeping exact model values.
    public let explicitCancelClearedKeysAndPreservedModel: Bool

    /// Proves that Low Power Mode lowered `preferredFrameRateRange.maximum` to 60 Hz.
    public let lowPowerModeClampedMaxFPS: Bool

    /// Observed `preferredFrameRateRange.maximum` under normal power vs. Low Power Mode.
    public let normalPowerMaxFPS: Int?
    public let lowPowerMaxFPS: Int?

    /// Proves that display sleep cancelled active animations and suppressed new spatial animations.
    public let displaySleepSuppressedAnimations: Bool

    /// Proves that Reduce Motion cancelled running spatial keys mid-flight and suppressed new spatial keys.
    public let reducedMotionSuppressedSpatialKeys: Bool

    /// Proves that settled layers ended with zero active keys and exact target model values.
    public let settledFinalModelExact: Bool

    /// Number of retained layer hosts queried directly across window detach.
    public let detachHostsSampledCount: Int

    /// Active CA animation keys observed immediately before window detach.
    public let activeKeysBeforeDetach: Int

    /// Active CA animation keys queried directly on retained hosts after window detach.
    public let activeKeysAfterDetachDirect: Int

    /// Proves that window detach cleared active animations on direct strong host references.
    public let detachClearedAnimations: Bool

    /// Number of retained layer hosts queried directly across mounted plugin deactivation.
    public let mountedDeactivateHostsSampledCount: Int

    /// Active CA animation keys observed immediately before mounted plugin deactivation.
    public let activeKeysBeforeMountedDeactivate: Int

    /// Active CA animation keys queried directly on retained hosts while still mounted after deactivation.
    public let activeKeysAfterMountedDeactivateDirect: Int

    /// Proves that plugin `deactivate()` cleared animations while the views remained attached to a window.
    public let mountedDeactivateClearedAnimations: Bool

    /// Proves that both window detach and mounted plugin deactivation cleared all layer animations.
    public let teardownClearedAnimations: Bool

    /// Explicit runtime limitations or environmental caveats observed during execution.
    public let limitations: [String]

    /// Aggregates whether every required live Core Animation invariant passed (serialized into JSON reports).
    public let allChecksPassed: Bool

    /// Creates a Core Animation runtime evidence record and computes `allChecksPassed`.
    public init(
        windowWasVisible: Bool,
        observedAnimationKeys: [String],
        presentationSamples: [LivePresentationSample],
        presentationMovedMidFlight: Bool,
        pillInterruptionVerdict: FocusPulsePillInterruptionVerdict,
        explicitCancelClearedKeysAndPreservedModel: Bool,
        lowPowerModeClampedMaxFPS: Bool,
        normalPowerMaxFPS: Int?,
        lowPowerMaxFPS: Int?,
        displaySleepSuppressedAnimations: Bool,
        reducedMotionSuppressedSpatialKeys: Bool,
        settledFinalModelExact: Bool,
        detachHostsSampledCount: Int,
        activeKeysBeforeDetach: Int,
        activeKeysAfterDetachDirect: Int,
        detachClearedAnimations: Bool,
        mountedDeactivateHostsSampledCount: Int,
        activeKeysBeforeMountedDeactivate: Int,
        activeKeysAfterMountedDeactivateDirect: Int,
        mountedDeactivateClearedAnimations: Bool,
        limitations: [String]
    ) {

        self.windowWasVisible                           = windowWasVisible
        self.observedAnimationKeys                      = observedAnimationKeys
        self.presentationSamples                        = presentationSamples
        self.presentationMovedMidFlight                 = presentationMovedMidFlight
        self.pillInterruptionVerdict                    = pillInterruptionVerdict
        self.interruptionRetargetedFromPresentation     = pillInterruptionVerdict.passed
        self.explicitCancelClearedKeysAndPreservedModel = explicitCancelClearedKeysAndPreservedModel
        self.lowPowerModeClampedMaxFPS                  = lowPowerModeClampedMaxFPS
        self.normalPowerMaxFPS                          = normalPowerMaxFPS
        self.lowPowerMaxFPS                             = lowPowerMaxFPS
        self.displaySleepSuppressedAnimations           = displaySleepSuppressedAnimations
        self.reducedMotionSuppressedSpatialKeys         = reducedMotionSuppressedSpatialKeys
        self.settledFinalModelExact                     = settledFinalModelExact
        self.detachHostsSampledCount                    = detachHostsSampledCount
        self.activeKeysBeforeDetach                     = activeKeysBeforeDetach
        self.activeKeysAfterDetachDirect                = activeKeysAfterDetachDirect
        self.detachClearedAnimations                    = detachClearedAnimations
        self.mountedDeactivateHostsSampledCount         = mountedDeactivateHostsSampledCount
        self.activeKeysBeforeMountedDeactivate          = activeKeysBeforeMountedDeactivate
        self.activeKeysAfterMountedDeactivateDirect     = activeKeysAfterMountedDeactivateDirect
        self.mountedDeactivateClearedAnimations         = mountedDeactivateClearedAnimations
        self.teardownClearedAnimations                  = detachClearedAnimations && mountedDeactivateClearedAnimations
        self.limitations                                = limitations
        self.allChecksPassed                            = windowWasVisible
            && !observedAnimationKeys.isEmpty
            && presentationMovedMidFlight
            && pillInterruptionVerdict.passed
            && explicitCancelClearedKeysAndPreservedModel
            && lowPowerModeClampedMaxFPS
            && displaySleepSuppressedAnimations
            && reducedMotionSuppressedSpatialKeys
            && settledFinalModelExact
            && detachClearedAnimations
            && mountedDeactivateClearedAnimations

    }

}

// MARK: - Native AppKit / Core Animation Capture Engine

/// Renders native SwiftUI + AppKit `NSViewRepresentable` + `CALayer` surfaces at 2× Retina scale
/// and drives a visible non-activating window probe to measure real `presentation()` layer motion.
@MainActor
public enum HarnessNativeCapture {

    // MARK: - Offscreen 2× Rendering via NSHostingView (Supports NSViewRepresentable + CALayer)

    /// Renders `view` inside a layer-backed `NSHostingView` attached to an offscreen `NSWindow` at 2× scale.
    ///
    /// Unlike `ImageRenderer`, this path rasterizes both SwiftUI hierarchy and native AppKit
    /// `NSViewRepresentable` (`CALayer` / `CAShapeLayer` / `Form` / `Stepper` / `TextField`) views.
    public static func renderOffscreenPNG<Content: View>(
        _ view: Content,
        size: CGSize,
        appearanceName: NSAppearance.Name = .darkAqua,
        scale: CGFloat = 2.0,
        outputURL: URL
    ) throws -> (pngData: Data, cgImage: CGImage, sha256: String) {

        let hosting = NSHostingView(rootView: view)
        hosting.frame      = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.appearance = NSAppearance(named: appearanceName)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance      = NSAppearance(named: appearanceName)
        window.isOpaque        = false
        window.backgroundColor = .clear
        window.contentView     = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // Pump one short RunLoop turn so SwiftUI + NSViewRepresentable complete their initial
        // updateNSView pass and CALayer geometry commits cleanly before capture.
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        let cgImage = try snapshotView(hosting, logicalSize: size, scale: scale, usePresentation: false)
        let pngData = try encodePNG(cgImage)

        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try pngData.write(to: outputURL, options: .atomic)

        window.contentView = nil
        window.close()

        return (pngData, cgImage, sha256Hex(pngData))

    }

    /// Evaluates Dynamic Island camera-cutout keepout clearance on a clean (no-guide) render
    /// using `MacHooSDKTesting.MacHooSnapshotRenderer.isCameraKeepoutClear`.
    public static func verifyDynamicIslandKeepoutClear<Content: View>(
        _ content: Content,
        tier: NotchPresentationTier,
        prefersReducedMotion: Bool = false
    ) throws -> Bool {

        let size = HarnessShellChromeView<Content>.shellSize(surfaceKind: .dynamicIsland, tier: tier)
        let cleanShell = HarnessShellChromeView(
            surfaceKind: .dynamicIsland,
            tier: tier,
            showGeometryGuide: false,
            showShellStroke: false,
            prefersReducedMotion: prefersReducedMotion,
            isLowPowerMode: false
        ) {
            content
        }
        .background(Color.black)

        let hosting = NSHostingView(rootView: cleanShell)
        hosting.frame      = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance      = NSAppearance(named: .darkAqua)
        window.isOpaque        = true
        window.backgroundColor = .black
        window.contentView     = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        let cgImage  = try snapshotView(hosting, logicalSize: size, scale: 2.0, usePresentation: false)

        window.contentView = nil
        window.close()

        // Reuse MacHooSDKTesting.MacHooSnapshotRenderer directly over the rasterized AppKit + CA
        // image so camera-cutout pixel scanning stays single-sourced with the public SDK.
        let artifact = try MacHooSnapshotRenderer.render(
            Image(decorative: cgImage, scale: 2.0)
                .resizable()
                .interpolation(.none)
                .frame(width: size.width, height: size.height),
            size: size,
            environment: HostEnvironmentInfo(
                surfaceKind: .dynamicIsland,
                cameraCutout: .standardPill,
                prefersReducedMotion: prefersReducedMotion
            ),
            scale: 2.0
        )

        return MacHooSnapshotRenderer.isCameraKeepoutClear(
            in: artifact,
            surfaceWidth: size.width,
            cutout: .standardPill
        )

    }

    // MARK: - Live Visible-Window Core Animation Probe

    /// Mounts `controller.plugin`'s own expanded view in a small, non-activating visible `NSPanel`,
    /// drives real interactions, samples `CALayer.presentation()` mid-flight, captures intermediate
    /// and settled PNG frames, tests interruption/cancellation/Low Power/Display Sleep/Reduce Motion,
    /// and verifies clean teardown.
    public static func runLiveCoreAnimationProbe(
        controller: HarnessHostController,
        shotsDirectory: URL
    ) async throws -> (evidence: CoreAnimationRuntimeEvidence, captures: [HarnessCaptureArtifact]) {

        var captures: [HarnessCaptureArtifact] = []
        var samples: [LivePresentationSample]  = []
        var limitations: [String]              = []

        controller.surfaceKind          = .dynamicIsland
        controller.prefersReducedMotion = false
        controller.simulatedLowPowerMode = false
        controller.simulatedDisplayAsleep = false
        controller.plugin.state.motionInspector.resetEvents()

        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])

        let size = HarnessShellChromeView<EmptyView>.shellSize(surfaceKind: .dynamicIsland, tier: .expanded)
        let rootView = LiveProbeShellView(controller: controller)
        let hosting  = NSHostingView(rootView: rootView)
        hosting.frame      = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.appearance = NSAppearance(named: .darkAqua)

        // Position unobtrusively near top-center without activating the process or stealing focus.
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let panelOrigin = NSPoint(
            x: screenFrame.midX - size.width / 2.0,
            y: screenFrame.maxY - size.height - 28.0
        )
        let panel = NSPanel(
            contentRect: NSRect(origin: panelOrigin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.appearance      = NSAppearance(named: .darkAqua)
        panel.isOpaque        = false
        panel.backgroundColor = .clear
        panel.hasShadow       = true
        panel.level           = .floating
        panel.ignoresMouseEvents = true
        panel.contentView     = hosting
        panel.orderFrontRegardless()

        pumpRunLoop(seconds: 0.08, hosting: hosting)
        let windowVisible = panel.isVisible

        if !windowVisible {

            limitations.append("WindowServer did not report the verification NSPanel as visible in this session.")

        }

        // 1. Baseline frame (Calm cadence, settled)
        let startSnapshots = controller.plugin.state.motionInspector.captureAllSnapshots()
        samples.append(LivePresentationSample(elapsedMilliseconds: 0, layers: startSnapshots))
        let startCalmX = startSnapshots.first(where: { $0.layerName == "cadence.pill" })?.modelValue ?? 0
        let startStroke = startSnapshots.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? 0

        captures.append(
            try writeLiveFrame(
                hosting: hosting,
                size: size,
                usePresentation: false,
                fileName: "ca_01_start_calm.png",
                shotsDirectory: shotsDirectory
            )
        )

        // 2. Trigger real interaction: switch Calm -> Deep and commit a Pulse!
        controller.plugin.state.motionInspector.resetEvents()
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        try await controller.sendAction("pulse")
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // Capture immediate animation keys & mid-flight presentation() values before doing disk I/O.
        pumpRunLoop(seconds: 0.035, hosting: hosting)
        let mid1 = controller.plugin.state.motionInspector.captureAllSnapshots()
        samples.append(LivePresentationSample(elapsedMilliseconds: 35, layers: mid1))

        let observedKeysSet = Set(
            mid1.flatMap(\.activeAnimationKeys)
                + controller.plugin.state.motionInspector.recordedEvents.map(\.animationKey)
        )
        let normalMaxFPS = controller.plugin.state.motionInspector.recordedEvents
            .first(where: { $0.animationKey == FocusPulseAnimationKey.cadencePillPositionX })?
            .preferredMaxFPS

        pumpRunLoop(seconds: 0.035, hosting: hosting)
        let mid2 = controller.plugin.state.motionInspector.captureAllSnapshots()
        samples.append(LivePresentationSample(elapsedMilliseconds: 70, layers: mid2))

        captures.append(
            try writeLiveFrame(
                hosting: hosting,
                size: size,
                usePresentation: true,
                fileName: "ca_02_midflight_deep.png",
                shotsDirectory: shotsDirectory
            )
        )

        let targetDeepX      = mid1.first(where: { $0.layerName == "cadence.pill" })?.modelValue ?? startCalmX
        let targetDeepStroke = mid1.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? startStroke

        let mid1PillPres   = mid1.first(where: { $0.layerName == "cadence.pill" })?.presentationValue
        let mid2PillPres   = mid2.first(where: { $0.layerName == "cadence.pill" })?.presentationValue
        let mid1StrokePres = mid1.first(where: { $0.layerName == "ring.progress" })?.presentationValue
        let mid2StrokePres = mid2.first(where: { $0.layerName == "ring.progress" })?.presentationValue

        let pillMoved = isPresentationIntermediateOrMoving(
            start: startCalmX,
            target: targetDeepX,
            sampleA: mid1PillPres,
            sampleB: mid2PillPres
        )
        let strokeMoved = isPresentationIntermediateOrMoving(
            start: startStroke,
            target: targetDeepStroke,
            sampleA: mid1StrokePres,
            sampleB: mid2StrokePres
        )
        let presentationMoved = pillMoved || strokeMoved

        // 3. Dedicated mid-flight interruption sequence (zero PNG/disk I/O between start and interrupt):
        //    snap cleanly back to Calm, launch Calm -> Deep, wait via bounded live presentation check
        //    until cadence.pill is strictly between start and target (never near settled/overshot model),
        //    interrupt to Calm, inspect the ACTUAL attached CASpringAnimation immediately, and evaluate.
        let travelSpan         = abs(targetDeepX - startCalmX)
        let minStartClearance  = max(25.0, travelSpan * 0.14)
        let minTargetClearance = max(35.0, travelSpan * 0.18)

        var preInterruptPresX: Double?
        for _ in 0..<2 {

            try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])
            hosting.layoutSubtreeIfNeeded()
            CATransaction.flush()
            controller.plugin.state.motionInspector.cancelAllAnimations()
            CATransaction.flush()

            try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
            hosting.layoutSubtreeIfNeeded()
            CATransaction.flush()

            if let caughtPresX = awaitBoundedMidFlightPillPresentation(
                inspector: controller.plugin.state.motionInspector,
                hosting: hosting,
                startX: startCalmX,
                targetX: targetDeepX,
                minStartClearance: minStartClearance,
                minTargetClearance: minTargetClearance,
                timeoutSeconds: 0.25
            ) {

                preInterruptPresX = caughtPresX
                break

            }

        }

        let interruptEventOffset = controller.plugin.state.motionInspector.recordedEvents.count
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // Inspect the ACTUAL attached CASpringAnimation on cadence.pill right after committing.
        let immediatePostInterruptSnapshots = controller.plugin.state.motionInspector.captureAllSnapshots()
        let attachedPillSnapshot = immediatePostInterruptSnapshots.first(where: { $0.layerName == "cadence.pill" })

        pumpRunLoop(seconds: 0.035, hosting: hosting)

        let newInterruptEvents = Array(
            controller.plugin.state.motionInspector.recordedEvents.dropFirst(interruptEventOffset)
        )
        let pillVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: newInterruptEvents,
            preInterruptPresentationX: preInterruptPresX,
            oldModelTargetX: targetDeepX,
            requestedDestinationX: startCalmX,
            attachedPillSnapshot: attachedPillSnapshot
        )

        if !pillVerdict.passed, let reason = pillVerdict.failureReason {

            limitations.append("Pill interruption check failed: \(reason)")

        }

        samples.append(
            LivePresentationSample(
                elapsedMilliseconds: 135,
                layers: controller.plugin.state.motionInspector.captureAllSnapshots()
            )
        )
        captures.append(
            try writeLiveFrame(
                hosting: hosting,
                size: size,
                usePresentation: true,
                fileName: "ca_03_interrupted_retarget.png",
                shotsDirectory: shotsDirectory
            )
        )

        // 4. Explicit cancellation mid-flight: must clear all animation keys while preserving model target.
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.025, hosting: hosting)

        let beforeCancelSnapshots = controller.plugin.state.motionInspector.captureAllSnapshots()
        let beforeCancelCount     = beforeCancelSnapshots.reduce(0) { $0 + $1.activeAnimationKeys.count }
        let expectedModelPillX    = beforeCancelSnapshots.first(where: { $0.layerName == "cadence.pill" })?.modelValue ?? 0

        controller.plugin.state.motionInspector.cancelAllAnimations()
        CATransaction.flush()

        let afterCancelSnapshots = controller.plugin.state.motionInspector.captureAllSnapshots()
        let afterCancelCount     = afterCancelSnapshots.reduce(0) { $0 + $1.activeAnimationKeys.count }
        let afterCancelModelX    = afterCancelSnapshots.first(where: { $0.layerName == "cadence.pill" })?.modelValue ?? -1
        let cancelPassed         = beforeCancelCount > 0
            && afterCancelCount == 0
            && abs(afterCancelModelX - expectedModelPillX) < 0.01

        // 5. Full settle check (Steady cadence)
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.steady.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.90, hosting: hosting)

        let settledSnapshots = controller.plugin.state.motionInspector.captureAllSnapshots()
        samples.append(LivePresentationSample(elapsedMilliseconds: 1080, layers: settledSnapshots))

        let settledActiveCount = settledSnapshots.reduce(0) { $0 + $1.activeAnimationKeys.count }
        let settledStroke      = settledSnapshots.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? -1
        let settledExact       = settledActiveCount == 0
            && abs(settledStroke - controller.plugin.state.visualProgress) < 0.005

        captures.append(
            try writeLiveFrame(
                hosting: hosting,
                size: size,
                usePresentation: false,
                fileName: "ca_04_settled_steady.png",
                shotsDirectory: shotsDirectory
            )
        )

        // 6. Low Power Mode frame-rate range check (must clamp preferred maximum FPS to 60).
        controller.plugin.state.motionInspector.resetEvents()
        controller.simulatedLowPowerMode = true
        pumpRunLoop(seconds: 0.03, hosting: hosting)
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        let lowPowerFPS = controller.plugin.state.motionInspector.recordedEvents
            .first(where: { $0.animationKey == FocusPulseAnimationKey.cadencePillPositionX })?
            .preferredMaxFPS
        let lowPowerClamped = (lowPowerFPS ?? 120) <= 60

        // Reset Low Power Mode before testing display sleep & Reduce Motion.
        controller.simulatedLowPowerMode = false
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        // 7. Display Sleep check: cancels in-flight animations and blocks new spatial animations.
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        controller.plugin.state.motionInspector.resetEvents()

        controller.pushDisplaySleep(true)
        pumpRunLoop(seconds: 0.03, hosting: hosting)
        let activeDuringSleep = controller.plugin.state.motionInspector.totalActiveAnimationCount

        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        let eventsDuringSleep = controller.plugin.state.motionInspector.recordedEvents
        let displaySleepSuppressed = activeDuringSleep == 0 && eventsDuringSleep.isEmpty

        controller.pushDisplaySleep(false)
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        // 8. Reduce Motion check: first flip Reduce Motion mid-flight with NO preceding cancel or
        //    target change and verify all spatial keys stop immediately while preserving final models,
        //    then verify subsequent actions suppress spatial keys and use opacity crossfade only.
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.025, hosting: hosting)

        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        try await controller.sendAction("pulse")
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.025, hosting: hosting)

        let beforeMidFlightRM      = controller.plugin.state.motionInspector.captureAllSnapshots()
        let activeSpatialBeforeRM  = beforeMidFlightRM.flatMap(\.activeAnimationKeys)
            .filter { FocusPulseAnimationKey.spatialKeys.contains($0) }
            .count

        controller.plugin.state.motionInspector.resetEvents()
        controller.prefersReducedMotion = true
        pumpRunLoop(seconds: 0.04, hosting: hosting)

        let afterMidFlightRM       = controller.plugin.state.motionInspector.captureAllSnapshots()
        let remainingSpatialOnRM   = afterMidFlightRM.flatMap(\.activeAnimationKeys)
            .filter { FocusPulseAnimationKey.spatialKeys.contains($0) }
            .count
        let midFlightRMModelStroke = afterMidFlightRM.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? -1
        let midFlightRMPassed      = activeSpatialBeforeRM > 0
            && remainingSpatialOnRM == 0
            && abs(midFlightRMModelStroke - controller.plugin.state.visualProgress) < 0.005

        controller.plugin.state.motionInspector.resetEvents()
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])
        try await controller.sendAction("pulse")
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        let reducedEvents       = controller.plugin.state.motionInspector.recordedEvents
        let reducedSnapshots    = controller.plugin.state.motionInspector.captureAllSnapshots()
        let emittedSpatialKeys  = reducedEvents.contains { FocusPulseAnimationKey.spatialKeys.contains($0.animationKey) }
        let emittedOpacityFade  = reducedEvents.contains { $0.animationKey == FocusPulseAnimationKey.reducedMotionOpacity }
        let reducedStrokeModel  = reducedSnapshots.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? -1
        let reducedMotionPassed = midFlightRMPassed
            && !emittedSpatialKeys
            && emittedOpacityFade
            && abs(reducedStrokeModel - controller.plugin.state.visualProgress) < 0.005

        // Restore normal motion preference and start fresh animations before testing direct detach cleanup.
        controller.prefersReducedMotion = false
        pumpRunLoop(seconds: 0.03, hosting: hosting)

        // 9a. Window detach cleanup: retain strong references to all mounted layer hosts, require
        //     active keys immediately before detach, then query those views directly after detach.
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        try await controller.sendAction("pulse")
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.025, hosting: hosting)

        let retainedHostsBeforeDetach = controller.plugin.state.motionInspector.mountedHosts()
        let activeKeysBeforeDetach    = retainedHostsBeforeDetach
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }

        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        CATransaction.flush()

        let activeKeysAfterDetachDirect = retainedHostsBeforeDetach
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        let detachCleared = !retainedHostsBeforeDetach.isEmpty
            && activeKeysBeforeDetach > 0
            && activeKeysAfterDetachDirect == 0

        // 9b. Plugin teardown cleanup while views remain mounted in a visible window: pin the
        //     extension's expanded surface so SwiftUI does not unmount on activity removal, prove
        //     active keys exist, call `deactivateExtension()`, and query retained hosts directly.
        let mountedController = HarnessHostController(surfaceKind: .dynamicIsland)
        try await mountedController.activateExtension()
        try await mountedController.sendAction("setCadence", parameters: ["cadence": FocusCadence.calm.rawValue])

        let pinnedExpandedView = mountedController.activeActivity?.expanded?.makeView()
            ?? AnyView(EmptyView())
        let mountedHosting = NSHostingView(
            rootView: HarnessShellChromeView(
                surfaceKind: .dynamicIsland,
                tier: .expanded,
                showGeometryGuide: true,
                prefersReducedMotion: false,
                isLowPowerMode: false
            ) {
                pinnedExpandedView
            }
        )
        mountedHosting.frame      = NSRect(origin: .zero, size: size)
        mountedHosting.wantsLayer = true
        mountedHosting.appearance = NSAppearance(named: .darkAqua)

        let mountedPanel = NSPanel(
            contentRect: NSRect(origin: panelOrigin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        mountedPanel.isReleasedWhenClosed = false
        mountedPanel.appearance           = NSAppearance(named: .darkAqua)
        mountedPanel.isOpaque             = false
        mountedPanel.backgroundColor      = .clear
        mountedPanel.hasShadow            = true
        mountedPanel.level                = .floating
        mountedPanel.ignoresMouseEvents   = true
        mountedPanel.contentView          = mountedHosting
        mountedPanel.orderFrontRegardless()
        pumpRunLoop(seconds: 0.06, hosting: mountedHosting)

        try await mountedController.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        try await mountedController.sendAction("pulse")
        mountedHosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        pumpRunLoop(seconds: 0.025, hosting: mountedHosting)

        let retainedMountedHosts              = mountedController.plugin.state.motionInspector.mountedHosts()
        let activeKeysBeforeMountedDeactivate = retainedMountedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }

        try await mountedController.deactivateExtension()
        CATransaction.flush()

        let stillMountedInWindow                   = mountedHosting.window === mountedPanel
            && !mountedController.plugin.state.motionInspector.mountedHosts().isEmpty
        let activeKeysAfterMountedDeactivateDirect = retainedMountedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        let mountedDeactivateCleared = stillMountedInWindow
            && !retainedMountedHosts.isEmpty
            && activeKeysBeforeMountedDeactivate > 0
            && activeKeysAfterMountedDeactivateDirect == 0

        mountedPanel.orderOut(nil)
        mountedPanel.contentView = nil
        mountedPanel.close()
        await mountedController.tearDown()

        if !presentationMoved {

            limitations.append("CALayer.presentation() did not report distinct intermediate values during the visible-window probe.")

        }

        let evidence = CoreAnimationRuntimeEvidence(
            windowWasVisible: windowVisible,
            observedAnimationKeys: observedKeysSet.sorted(),
            presentationSamples: samples,
            presentationMovedMidFlight: presentationMoved,
            pillInterruptionVerdict: pillVerdict,
            explicitCancelClearedKeysAndPreservedModel: cancelPassed,
            lowPowerModeClampedMaxFPS: lowPowerClamped,
            normalPowerMaxFPS: normalMaxFPS,
            lowPowerMaxFPS: lowPowerFPS,
            displaySleepSuppressedAnimations: displaySleepSuppressed,
            reducedMotionSuppressedSpatialKeys: reducedMotionPassed,
            settledFinalModelExact: settledExact,
            detachHostsSampledCount: retainedHostsBeforeDetach.count,
            activeKeysBeforeDetach: activeKeysBeforeDetach,
            activeKeysAfterDetachDirect: activeKeysAfterDetachDirect,
            detachClearedAnimations: detachCleared,
            mountedDeactivateHostsSampledCount: retainedMountedHosts.count,
            activeKeysBeforeMountedDeactivate: activeKeysBeforeMountedDeactivate,
            activeKeysAfterMountedDeactivateDirect: activeKeysAfterMountedDeactivateDirect,
            mountedDeactivateClearedAnimations: mountedDeactivateCleared,
            limitations: limitations
        )

        return (evidence, captures)

    }

    // MARK: - Private Snapshot & Geometry Helpers

    /// Runs short bounded RunLoop slices until `cadence.pill` carries an active `position.x` spring
    /// strictly inside `(startX + minStartClearance ... targetX - minTargetClearance)`, preventing
    /// late/overshot pre-interrupt samples without loosening interruption assertions.
    private static func awaitBoundedMidFlightPillPresentation(
        inspector: FocusPulseMotionInspector,
        hosting: NSView,
        startX: Double,
        targetX: Double,
        minStartClearance: Double,
        minTargetClearance: Double,
        timeoutSeconds: TimeInterval
    ) -> Double? {

        let low      = min(startX, targetX)
        let high     = max(startX, targetX)
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while Date() < deadline {

            RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.005)))
            hosting.layoutSubtreeIfNeeded()
            CATransaction.flush()

            guard let pill = inspector.captureAllSnapshots().first(where: { $0.layerName == "cadence.pill" }),
                  pill.activeAnimationKeys.contains(FocusPulseAnimationKey.cadencePillPositionX),
                  let presX = pill.presentationValue
            else { continue }

            let strictlyBetween    = presX > low && presX < high
            let clearOfStart       = abs(presX - startX) >= minStartClearance
            let clearOfDestination = abs(presX - targetX) >= minTargetClearance
            if strictlyBetween && clearOfStart && clearOfDestination {

                return presX

            }

            // Stop early if the spring already passed near or beyond target so a clean retry can fire.
            if abs(presX - targetX) < minTargetClearance && abs(presX - startX) > minStartClearance {

                return nil

            }

        }

        return nil

    }

    private static func pumpRunLoop(seconds: TimeInterval, hosting: NSView) {

        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {

            RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.01)))

        }

        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

    }

    private static func isPresentationIntermediateOrMoving(
        start: Double,
        target: Double,
        sampleA: Double?,
        sampleB: Double?
    ) -> Bool {

        guard abs(target - start) > 0.001 else { return false }

        let low  = min(start, target)
        let high = max(start, target)

        let aIntermediate = sampleA.map { $0 > low + 0.001 && $0 < high - 0.001 } ?? false
        let bIntermediate = sampleB.map { $0 > low + 0.001 && $0 < high - 0.001 } ?? false
        let deltaMoved: Bool
        if let a = sampleA, let b = sampleB {

            deltaMoved = abs(b - a) > 0.001

        } else {

            deltaMoved = false

        }

        return aIntermediate || bIntermediate || deltaMoved

    }

    private static func writeLiveFrame(
        hosting: NSView,
        size: CGSize,
        usePresentation: Bool,
        fileName: String,
        shotsDirectory: URL
    ) throws -> HarnessCaptureArtifact {

        let cgImage = try snapshotView(hosting, logicalSize: size, scale: 2.0, usePresentation: usePresentation)
        let pngData = try encodePNG(cgImage)
        let url     = shotsDirectory.appendingPathComponent(fileName)

        try FileManager.default.createDirectory(at: shotsDirectory, withIntermediateDirectories: true)
        try pngData.write(to: url, options: .atomic)

        return HarnessCaptureArtifact(
            fileName: fileName,
            category: "live_window_runtime",
            surfaceKind: NotchSurfaceKind.dynamicIsland.rawValue,
            tier: NotchPresentationTier.expanded.rawValue,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            scale: 2.0,
            sha256: sha256Hex(pngData),
            cameraKeepoutClear: nil,
            isFixture: true
        )

    }

    private static func snapshotView(
        _ view: NSView,
        logicalSize: CGSize,
        scale: CGFloat,
        usePresentation: Bool
    ) throws -> CGImage {

        let pixelWidth  = max(1, Int((logicalSize.width * scale).rounded()))
        let pixelHeight = max(1, Int((logicalSize.height * scale).rounded()))

        if usePresentation, let rootLayer = view.layer {

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {

                throw MacHooError.invalidWirePayload(reason: "Failed to allocate CGContext for presentation render.")

            }

            // Flip vertical coordinate system when rendering flipped AppKit/SwiftUI layer trees so
            // captured live presentation frames match upright screen orientation.
            if view.isFlipped {

                ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
                ctx.scaleBy(x: scale, y: -scale)

            } else {

                ctx.scaleBy(x: scale, y: scale)

            }

            let renderLayer = rootLayer.presentation() ?? rootLayer
            renderLayer.render(in: ctx)

            if let image = ctx.makeImage() {

                return image

            }

        }

        // Standard 2× Retina AppKit view rasterization preserving SwiftUI + NSViewRepresentable layers.
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {

            throw MacHooError.invalidWirePayload(reason: "Failed to allocate 2x NSBitmapImageRep.")

        }

        rep.size = logicalSize
        view.cacheDisplay(in: NSRect(origin: .zero, size: logicalSize), to: rep)

        guard let cgImage = rep.cgImage else {

            throw MacHooError.invalidWirePayload(reason: "NSBitmapImageRep did not produce a CGImage.")

        }

        return cgImage

    }

    private static func encodePNG(_ cgImage: CGImage) throws -> Data {

        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {

            throw MacHooError.invalidWirePayload(reason: "Failed to create PNG image destination.")

        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {

            throw MacHooError.invalidWirePayload(reason: "Failed to finalize PNG output.")

        }

        return mutable as Data

    }

    private static func sha256Hex(_ data: Data) -> String {

        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

    }

}

// MARK: - Reactive Shell Wrapper for Live Window Probe

/// Observes `HarnessHostController` so the visible verification panel re-renders immediately
/// when `FocusPulsePlugin` republishes updated `NotchActivity` slots or host policies change.
private struct LiveProbeShellView: View {

    let controller: HarnessHostController

    var body: some View {

        HarnessShellChromeView(
            surfaceKind: controller.surfaceKind,
            tier: .expanded,
            showGeometryGuide: true,
            prefersReducedMotion: controller.prefersReducedMotion,
            isLowPowerMode: controller.simulatedLowPowerMode
        ) {
            if let expandedSlot = controller.activeActivity?.expanded {

                expandedSlot.makeView()

            } else {

                Text("No active extension surface")
                    .foregroundStyle(.secondary)

            }
        }

    }

}
