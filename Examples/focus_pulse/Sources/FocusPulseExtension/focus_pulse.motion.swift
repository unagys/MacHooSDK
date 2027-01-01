import AppKit
import Foundation
import QuartzCore
import SwiftUI

// MARK: - Explicit Core Animation Keys

/// Canonical `CAAnimation` keys attached to `FocusPulse` layers for deterministic inspection,
/// mid-flight retargeting, and teardown verification.
public enum FocusPulseAnimationKey {

    /// `CASpringAnimation` driving `CAShapeLayer.strokeEnd` on the focus progress ring.
    public static let ringStrokeEnd = "focusPulse.ring.strokeEnd.spring"

    /// `CAKeyframeAnimation` driving `CALayer.transform.scale` on deliberate pulse commits.
    public static let ringBeatScale = "focusPulse.ring.beat.keyframe"

    /// `CASpringAnimation` driving `CALayer.transform.scale.x` on the focus intensity meter fill.
    public static let meterFillScaleX = "focusPulse.meter.fill.scaleX.spring"

    /// `CASpringAnimation` driving `CALayer.position.x` on the sliding cadence selection capsule.
    public static let cadencePillPositionX = "focusPulse.cadence.pill.positionX.spring"

    /// `CASpringAnimation` driving `CALayer.bounds.size.width` on the sliding cadence selection capsule.
    public static let cadencePillWidth = "focusPulse.cadence.pill.width.spring"

    /// `CABasicAnimation` driving `CALayer.opacity` when Reduce Motion suppresses spatial movement.
    public static let reducedMotionOpacity = "focusPulse.reduced.opacity"

    /// All spatial Core Animation keys suppressed when Reduce Motion is enabled.
    public static let spatialKeys: Set<String> = [
        ringStrokeEnd,
        ringBeatScale,
        meterFillScaleX,
        cadencePillPositionX,
        cadencePillWidth
    ]

}

// MARK: - Motion Policy

/// Controls Core Animation eligibility and frame-rate policy based on accessibility, power, display,
/// and visibility state.
public struct FocusPulseMotionPolicy: Sendable, Hashable, Codable {

    /// Indicates whether macOS or host Reduce Motion is active.
    public let reducedMotion: Bool

    /// Indicates whether macOS or host Low Power Mode is active.
    public let isLowPowerMode: Bool

    /// Indicates whether the host reports display sleep.
    public let isDisplayAsleep: Bool

    /// Indicates whether the surface is visible, attached to a window, and not idle.
    public let isActive: Bool

    /// Creates a motion policy snapshot.
    public init(
        reducedMotion: Bool,
        isLowPowerMode: Bool,
        isDisplayAsleep: Bool,
        isActive: Bool
    ) {

        self.reducedMotion   = reducedMotion
        self.isLowPowerMode  = isLowPowerMode
        self.isDisplayAsleep = isDisplayAsleep
        self.isActive        = isActive

    }

    /// Returns `true` when explicit spatial `CASpringAnimation` and `CAKeyframeAnimation` are permitted.
    public var allowsSpatialAnimation: Bool {

        isActive && !isDisplayAsleep && !reducedMotion

    }

    /// Returns `true` when a restrained opacity crossfade is permitted under Reduce Motion.
    public var allowsReducedCrossfade: Bool {

        isActive && !isDisplayAsleep && reducedMotion

    }

    /// Returns the preferred frame-rate range tuned for normal vs. Low Power Mode operation.
    public var preferredFrameRateRange: CAFrameRateRange {

        if isLowPowerMode {

            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)

        }

        return CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)

    }

    /// Returns the preferred maximum frame rate as an integer for machine-readable reporting.
    public var preferredMaxFPS: Int {

        Int(preferredFrameRateRange.maximum.rounded())

    }

}

// MARK: - Explicit Core Animation Factory

/// Builds explicit `CASpringAnimation`, `CAKeyframeAnimation`, and `CABasicAnimation` instances
/// using physical response/damping parameters and policy-aware frame-rate ranges.
public enum FocusPulseCAFactory {

    /// Builds an explicit `CASpringAnimation` from perceptual `response` (seconds) and `dampingRatio`.
    ///
    /// - Parameters:
    ///   - keyPath: Animatable `CALayer` or `CAShapeLayer` key path.
    ///   - fromValue: Live start value sampled from `presentation()` when retargeting mid-flight.
    ///   - toValue: Final model value already committed to the model layer.
    ///   - response: Spring response time in seconds.
    ///   - dampingRatio: Damping ratio (`< 1` subtle settle, `1` critically damped).
    ///   - initialVelocity: Initial normalized spring velocity carried across interruptions.
    ///   - policy: Active motion policy supplying `preferredFrameRateRange`.
    /// - Returns: Configured `CASpringAnimation` ready to attach via `CALayer.add(_:forKey:)`.
    public static func makeSpring(
        keyPath: String,
        fromValue: Any,
        toValue: Any,
        response: Double,
        dampingRatio: Double,
        initialVelocity: CGFloat = 0,
        policy: FocusPulseMotionPolicy
    ) -> CASpringAnimation {

        let clampedResponse = max(0.08, response)
        let clampedDamping  = max(0.45, min(1.2, dampingRatio))
        let omega           = (2.0 * Double.pi) / clampedResponse

        let animation                   = CASpringAnimation(keyPath: keyPath)
        animation.mass                  = 1.0
        animation.stiffness             = CGFloat(omega * omega)
        animation.damping               = CGFloat(2.0 * clampedDamping * omega)
        animation.initialVelocity       = max(-6.0, min(6.0, initialVelocity))
        animation.fromValue             = fromValue
        animation.toValue               = toValue
        animation.duration              = animation.settlingDuration
        animation.isRemovedOnCompletion = true
        animation.preferredFrameRateRange = policy.preferredFrameRateRange

        return animation

    }

    /// Builds a finite, non-repeating `CAKeyframeAnimation` scale beat for deliberate pulse actions.
    ///
    /// - Parameter policy: Active motion policy supplying `preferredFrameRateRange`.
    /// - Returns: Configured `CAKeyframeAnimation` settling cleanly back to `1.0`.
    public static func makePulseBeatKeyframe(policy: FocusPulseMotionPolicy) -> CAKeyframeAnimation {

        let animation                     = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.values                  = [1.0, 1.14, 0.97, 1.0]
        animation.keyTimes                = [0.0, 0.28, 0.68, 1.0]
        animation.timingFunctions         = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeOut)
        ]
        animation.duration                = 0.34
        animation.isRemovedOnCompletion   = true
        animation.preferredFrameRateRange = policy.preferredFrameRateRange

        return animation

    }

    /// Builds a short opacity crossfade `CABasicAnimation` used exclusively when Reduce Motion is enabled.
    ///
    /// - Parameter policy: Active motion policy supplying `preferredFrameRateRange`.
    /// - Returns: Configured `CABasicAnimation` for `opacity` with zero spatial movement.
    public static func makeReducedCrossfade(policy: FocusPulseMotionPolicy) -> CABasicAnimation {

        let animation                     = CABasicAnimation(keyPath: "opacity")
        animation.fromValue               = 0.62
        animation.toValue                 = 1.0
        animation.duration                = 0.14
        animation.timingFunction          = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion   = true
        animation.preferredFrameRateRange = policy.preferredFrameRateRange

        return animation

    }

}

// MARK: - Live Core Animation Inspection & Diagnostics

/// Captures a single layer's model state, live presentation value, and active animation keys.
public struct FocusPulseLayerSnapshot: Sendable, Hashable, Codable {

    /// Logical identifier of the inspected layer (for example `"ring.progress"`).
    public let layerName: String

    /// Key path measured on both model and presentation layers.
    public let keyPath: String

    /// Current committed model-layer scalar value.
    public let modelValue: Double

    /// Current live `presentation()` scalar value, or `nil` when no presentation tree is attached.
    public let presentationValue: Double?

    /// Active explicit `CAAnimation` keys currently attached to the layer.
    public let activeAnimationKeys: [String]

    /// Preferred maximum frame rate of the first active animation, if any.
    public let activePreferredMaxFPS: Int?

    /// Concrete `CAAnimation` subclass attached directly to the live `CALayer`, if any.
    public let activeAnimationClass: String?

    /// Actual scalar `fromValue` read from the attached `CABasicAnimation`/`CASpringAnimation`, if any.
    public let activeAnimationFromValue: Double?

    /// Actual scalar `toValue` read from the attached `CABasicAnimation`/`CASpringAnimation`, if any.
    public let activeAnimationToValue: Double?

    /// Creates a layer inspection snapshot.
    public init(
        layerName: String,
        keyPath: String,
        modelValue: Double,
        presentationValue: Double?,
        activeAnimationKeys: [String],
        activePreferredMaxFPS: Int?,
        activeAnimationClass: String? = nil,
        activeAnimationFromValue: Double? = nil,
        activeAnimationToValue: Double? = nil
    ) {

        self.layerName                = layerName
        self.keyPath                  = keyPath
        self.modelValue               = modelValue
        self.presentationValue        = presentationValue
        self.activeAnimationKeys      = activeAnimationKeys
        self.activePreferredMaxFPS    = activePreferredMaxFPS
        self.activeAnimationClass     = activeAnimationClass
        self.activeAnimationFromValue = activeAnimationFromValue
        self.activeAnimationToValue   = activeAnimationToValue

    }

}

/// Records an explicit Core Animation transaction submitted by `FocusPulse` controls.
public struct FocusPulseAnimationEvent: Sendable, Hashable, Codable {

    /// Logical layer name receiving the animation.
    public let layerName: String

    /// Explicit animation key passed to `CALayer.add(_:forKey:)`.
    public let animationKey: String

    /// Animated Core Animation key path.
    public let keyPath: String

    /// Concrete `CAAnimation` subclass name (`CASpringAnimation`, `CAKeyframeAnimation`, `CABasicAnimation`).
    public let animationClass: String

    /// Starting scalar value (sampled from `presentation()` when retargeted mid-flight).
    public let fromValue: Double

    /// Target scalar value committed to the model layer.
    public let toValue: Double

    /// Indicates whether `fromValue` was sampled from a live mid-flight `presentation()` layer.
    public let retargetedFromPresentation: Bool

    /// Preferred maximum frame rate attached to the animation.
    public let preferredMaxFPS: Int

    /// Indicates whether Reduce Motion was active when the transaction ran.
    public let reducedMotion: Bool

    /// Creates an animation event record.
    public init(
        layerName: String,
        animationKey: String,
        keyPath: String,
        animationClass: String,
        fromValue: Double,
        toValue: Double,
        retargetedFromPresentation: Bool,
        preferredMaxFPS: Int,
        reducedMotion: Bool
    ) {

        self.layerName                  = layerName
        self.animationKey               = animationKey
        self.keyPath                    = keyPath
        self.animationClass             = animationClass
        self.fromValue                  = fromValue
        self.toValue                    = toValue
        self.retargetedFromPresentation = retargetedFromPresentation
        self.preferredMaxFPS            = preferredMaxFPS
        self.reducedMotion              = reducedMotion

    }

}

/// Protocol implemented by layer-backed `FocusPulse` AppKit views for inspection and cancellation.
@MainActor
public protocol FocusPulseAnimatableLayerHost: AnyObject {

    /// Logical control identifier (such as `"ring"`, `"cadencePill"`, `"meterBar"`).
    var hostIdentifier: String { get }

    /// Samples current model values, live `presentation()` values, and active `animationKeys()`.
    func captureLayerSnapshots() -> [FocusPulseLayerSnapshot]

    /// Cancels every active `CAAnimation` on all owned layers while keeping exact model-layer targets.
    func cancelAllAnimations()

}

/// Tracks live mounted Core Animation hosts weakly so tests and Harness runtime probes can verify
/// real `presentation()` changes, retargeting, cancellation, and cleanup without polling or retain cycles.
@MainActor
public final class FocusPulseMotionInspector {

    // MARK: - Private Types

    private struct WeakHost {

        weak var value: (any FocusPulseAnimatableLayerHost)?

    }

    // MARK: - Properties

    private var hosts: [WeakHost] = []

    /// Bounded chronological log of explicit Core Animation submissions.
    public private(set) var recordedEvents: [FocusPulseAnimationEvent] = []

    /// Maximum retained event entries to keep memory strictly bounded.
    private let maxEventCount = 128

    // MARK: - Lifecycle

    /// Creates an empty motion inspector.
    public init() {}

    // MARK: - Registration & Logging

    /// Registers a live `NSView` layer host weakly.
    public func register(_ host: any FocusPulseAnimatableLayerHost) {

        pruneDeadHosts()
        if !hosts.contains(where: { $0.value === host }) {

            hosts.append(WeakHost(value: host))

        }

    }

    /// Unregisters a `NSView` layer host when detaching from a window or tearing down.
    public func unregister(_ host: any FocusPulseAnimatableLayerHost) {

        hosts.removeAll { $0.value == nil || $0.value === host }

    }

    /// Appends a Core Animation submission event into the bounded diagnostics ring.
    public func record(_ event: FocusPulseAnimationEvent) {

        if recordedEvents.count >= maxEventCount {

            recordedEvents.removeFirst(recordedEvents.count - maxEventCount + 1)

        }

        recordedEvents.append(event)

    }

    /// Clears recorded animation events without disturbing mounted layer hosts.
    public func resetEvents() {

        recordedEvents.removeAll()

    }

    // MARK: - Live Queries & Teardown

    /// Returns strong references to every currently mounted Core Animation layer host so tests and
    /// runtime probes can inspect layers directly even after detach unregisters them.
    public func mountedHosts() -> [any FocusPulseAnimatableLayerHost] {

        pruneDeadHosts()
        return hosts.compactMap(\.value)

    }

    /// Returns snapshots across every currently mounted Core Animation host.
    public func captureAllSnapshots() -> [FocusPulseLayerSnapshot] {

        pruneDeadHosts()
        return hosts.compactMap(\.value).flatMap { $0.captureLayerSnapshots() }

    }

    /// Returns the total count of active explicit `CAAnimation` keys across all mounted layer hosts.
    public var totalActiveAnimationCount: Int {

        captureAllSnapshots().reduce(0) { $0 + $1.activeAnimationKeys.count }

    }

    /// Cancels every active `CAAnimation` on all mounted layer hosts immediately.
    public func cancelAllAnimations() {

        pruneDeadHosts()
        for entry in hosts {

            entry.value?.cancelAllAnimations()

        }

    }

    private func pruneDeadHosts() {

        hosts.removeAll { $0.value == nil }

    }

}

// MARK: - Pill Interruption Verdict Evaluator

/// Structured result verifying that a cadence-pill interruption retargeted its own `position.x`
/// `CASpringAnimation` from the live moving presentation position toward the requested destination.
public struct FocusPulsePillInterruptionVerdict: Sendable, Hashable, Codable {

    /// Indicates whether all pill-specific interruption invariants passed.
    public let passed: Bool

    /// Presentation X sampled immediately before triggering the interrupting action.
    public let preInterruptPresentationX: Double?

    /// Actual `fromValue` passed into the replacement `cadence.pill` `CASpringAnimation`.
    public let replacementFromX: Double?

    /// Actual `toValue` passed into the replacement `cadence.pill` `CASpringAnimation`.
    public let replacementToX: Double?

    /// Requested destination X for the interrupting cadence segment.
    public let requestedDestinationX: Double

    /// Concrete class name of the actual `CAAnimation` attached to `cadence.pill` right after interruption, if inspected.
    public let attachedAnimationClass: String?

    /// Actual `fromValue` read directly from the live attached `CASpringAnimation` on `cadence.pill`, if inspected.
    public let attachedFromX: Double?

    /// Actual `toValue` read directly from the live attached `CASpringAnimation` on `cadence.pill`, if inspected.
    public let attachedToX: Double?

    /// Human-readable reason explaining failure when `passed == false`, or `nil` when passing.
    public let failureReason: String?

    /// Creates a pill interruption verdict.
    public init(
        passed: Bool,
        preInterruptPresentationX: Double?,
        replacementFromX: Double?,
        replacementToX: Double?,
        requestedDestinationX: Double,
        attachedAnimationClass: String? = nil,
        attachedFromX: Double? = nil,
        attachedToX: Double? = nil,
        failureReason: String?
    ) {

        self.passed                    = passed
        self.preInterruptPresentationX = preInterruptPresentationX
        self.replacementFromX          = replacementFromX
        self.replacementToX            = replacementToX
        self.requestedDestinationX     = requestedDestinationX
        self.attachedAnimationClass    = attachedAnimationClass
        self.attachedFromX             = attachedFromX
        self.attachedToX               = attachedToX
        self.failureReason             = failureReason

    }

}

/// Evaluates explicit Core Animation event streams without accepting unrelated layer events or
/// springs restarted from stale model positions.
public enum FocusPulseMotionEvaluator {

    /// Verifies that `newEvents` recorded strictly after an interrupting cadence change contain a
    /// `cadence.pill` `position.x` `CASpringAnimation` starting near `preInterruptPresentationX`
    /// (and strictly away from `oldModelTargetX` and `requestedDestinationX`) and targeting
    /// `requestedDestinationX`. When `attachedPillSnapshot` is provided, also validates the actual
    /// live `CASpringAnimation` attached to `cadence.pill`.
    public static func evaluatePillInterruption(
        newEvents: [FocusPulseAnimationEvent],
        preInterruptPresentationX: Double?,
        oldModelTargetX: Double,
        requestedDestinationX: Double,
        attachedPillSnapshot: FocusPulseLayerSnapshot? = nil,
        presentationTolerance: Double = 35.0,
        destinationTolerance: Double = 1.0,
        modelSeparationThreshold: Double = 15.0
    ) -> FocusPulsePillInterruptionVerdict {

        let attachedClass = attachedPillSnapshot?.activeAnimationClass
        let attachedFrom  = attachedPillSnapshot?.activeAnimationFromValue
        let attachedTo    = attachedPillSnapshot?.activeAnimationToValue

        guard let presX = preInterruptPresentationX else {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: nil,
                replacementFromX: nil,
                replacementToX: nil,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Missing strictly mid-flight pre-interrupt presentation X for cadence.pill."
            )

        }

        // Verify the pre-interrupt sample itself was genuinely mid-flight and not already settled/overshot.
        let sampleAwayFromOldModel = abs(presX - oldModelTargetX) > modelSeparationThreshold
        let sampleAwayFromDest     = abs(presX - requestedDestinationX) > modelSeparationThreshold
        if !sampleAwayFromOldModel || !sampleAwayFromDest {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: nil,
                replacementToX: nil,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Pre-interrupt presentation X (\(presX)) was too close to start/destination (\(requestedDestinationX), \(oldModelTargetX)) to prove mid-flight retargeting."
            )

        }

        let pillEvents = newEvents.filter {
            $0.layerName == "cadence.pill"
                && $0.animationKey == FocusPulseAnimationKey.cadencePillPositionX
                && $0.keyPath == "position.x"
                && $0.animationClass == "CASpringAnimation"
        }

        guard let pillEvent = pillEvents.last else {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: nil,
                replacementToX: nil,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "No new cadence.pill position.x CASpringAnimation was recorded after interruption."
            )

        }

        guard pillEvent.retargetedFromPresentation else {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: pillEvent.fromValue,
                replacementToX: pillEvent.toValue,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Replacement cadence.pill spring was not marked retargetedFromPresentation."
            )

        }

        let awayFromOldModel   = abs(pillEvent.fromValue - oldModelTargetX) > modelSeparationThreshold
        let awayFromDest       = abs(pillEvent.fromValue - requestedDestinationX) > modelSeparationThreshold
        let nearPresentation   = abs(pillEvent.fromValue - presX) <= presentationTolerance
        let matchesDestination = abs(pillEvent.toValue - requestedDestinationX) <= destinationTolerance

        if !awayFromOldModel {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: pillEvent.fromValue,
                replacementToX: pillEvent.toValue,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Replacement cadence.pill spring started at the old model position instead of live presentation."
            )

        }

        if !awayFromDest || !nearPresentation {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: pillEvent.fromValue,
                replacementToX: pillEvent.toValue,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Replacement cadence.pill start (\(pillEvent.fromValue)) diverged from pre-interrupt presentation (\(presX))."
            )

        }

        if !matchesDestination {

            return FocusPulsePillInterruptionVerdict(
                passed: false,
                preInterruptPresentationX: presX,
                replacementFromX: pillEvent.fromValue,
                replacementToX: pillEvent.toValue,
                requestedDestinationX: requestedDestinationX,
                attachedAnimationClass: attachedClass,
                attachedFromX: attachedFrom,
                attachedToX: attachedTo,
                failureReason: "Replacement cadence.pill target (\(pillEvent.toValue)) did not match requested destination (\(requestedDestinationX))."
            )

        }

        if let attached = attachedPillSnapshot {

            let hasAttachedKey = attached.activeAnimationKeys.contains(FocusPulseAnimationKey.cadencePillPositionX)
            let isSpring       = attached.activeAnimationClass == "CASpringAnimation"
            guard hasAttachedKey,
                  isSpring,
                  let liveFrom = attached.activeAnimationFromValue,
                  let liveTo = attached.activeAnimationToValue
            else {

                return FocusPulsePillInterruptionVerdict(
                    passed: false,
                    preInterruptPresentationX: presX,
                    replacementFromX: pillEvent.fromValue,
                    replacementToX: pillEvent.toValue,
                    requestedDestinationX: requestedDestinationX,
                    attachedAnimationClass: attachedClass,
                    attachedFromX: attachedFrom,
                    attachedToX: attachedTo,
                    failureReason: "Actual live CASpringAnimation was not attached to cadence.pill after interruption."
                )

            }

            let attachedAwayFromOld   = abs(liveFrom - oldModelTargetX) > modelSeparationThreshold
            let attachedNearPres      = abs(liveFrom - presX) <= presentationTolerance
            let attachedMatchesDest   = abs(liveTo - requestedDestinationX) <= destinationTolerance
            if !attachedAwayFromOld || !attachedNearPres || !attachedMatchesDest {

                return FocusPulsePillInterruptionVerdict(
                    passed: false,
                    preInterruptPresentationX: presX,
                    replacementFromX: pillEvent.fromValue,
                    replacementToX: pillEvent.toValue,
                    requestedDestinationX: requestedDestinationX,
                    attachedAnimationClass: attachedClass,
                    attachedFromX: liveFrom,
                    attachedToX: liveTo,
                    failureReason: "Attached cadence.pill CASpringAnimation (from=\(liveFrom), to=\(liveTo)) did not match live retarget from \(presX) to \(requestedDestinationX)."
                )

            }

        }

        return FocusPulsePillInterruptionVerdict(
            passed: true,
            preInterruptPresentationX: presX,
            replacementFromX: pillEvent.fromValue,
            replacementToX: pillEvent.toValue,
            requestedDestinationX: requestedDestinationX,
            attachedAnimationClass: attachedClass,
            attachedFromX: attachedFrom,
            attachedToX: attachedTo,
            failureReason: nil
        )

    }

}

// MARK: - Core Animation Ring View (`CAShapeLayer` + `CASpringAnimation` + `CAKeyframeAnimation`)

/// Layer-hosted AppKit view driving the `FocusPulse` progress ring and pulse beat purely via
/// explicit Core Animation on `CAShapeLayer` and `CALayer`.
@MainActor
public final class FocusPulseRingLayerView: NSView, FocusPulseAnimatableLayerHost {

    // MARK: - Properties

    public let hostIdentifier = "ring"

    private let rootLayer      = CALayer()
    private let pulseLayer     = CALayer()
    private let trackLayer     = CAShapeLayer()
    private let progressLayer  = CAShapeLayer()
    private let glyphLayer     = CALayer()

    private weak var inspector: FocusPulseMotionInspector?

    private var currentProgress: CGFloat = 0.25
    private var currentBeatRevision: UInt64 = 0
    private var currentSymbolName: String = "scope"
    private var currentTintCGColor: CGColor = NSColor.systemGreen.cgColor
    private var currentPolicy = FocusPulseMotionPolicy(
        reducedMotion: false,
        isLowPowerMode: false,
        isDisplayAsleep: false,
        isActive: true
    )
    private var hasAppliedInitialState = false

    // MARK: - Lifecycle

    /// Creates a layer-hosted ring view sized to `frameRect`.
    public override init(frame frameRect: NSRect) {

        super.init(frame: frameRect)
        configureLayers()

    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {

        fatalError("FocusPulseRingLayerView does not support NSCoder initialization.")

    }

    public override var isFlipped: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {

        super.viewWillMove(toWindow: newWindow)

        if newWindow == nil {

            // Cancel active animations immediately when detaching from a window so hidden/closed
            // surfaces never keep Core Animation render-server transactions alive.
            cancelAllAnimations()
            inspector?.unregister(self)

        } else if let inspector {

            inspector.register(self)

        }

    }

    public override func viewDidChangeEffectiveAppearance() {

        super.viewDidChangeEffectiveAppearance()
        rebuildGlyphImage()

    }

    public override func layout() {

        super.layout()
        updateLayerGeometry()

    }

    // MARK: - Public Update API

    /// Updates ring progress, pulse beat revision, symbol, tint, and motion policy.
    ///
    /// - Parameters:
    ///   - progress: Target progress fraction clamped to `0.05...1.0`.
    ///   - beatRevision: Monotonic counter; incrementing triggers a finite `CAKeyframeAnimation` scale beat.
    ///   - symbolName: Center SF Symbol name.
    ///   - tintColor: Accent `NSColor` for the progress arc and glyph.
    ///   - policy: Active `FocusPulseMotionPolicy`.
    ///   - inspector: Optional `FocusPulseMotionInspector` receiving animation logs and weak registration.
    public func apply(
        progress: Double,
        beatRevision: UInt64,
        symbolName: String,
        tintColor: NSColor,
        policy: FocusPulseMotionPolicy,
        inspector: FocusPulseMotionInspector?
    ) {

        if self.inspector !== inspector {

            self.inspector?.unregister(self)
            self.inspector = inspector
            inspector?.register(self)

        } else if let inspector {

            inspector.register(self)

        }

        let clampedProgress = CGFloat(max(0.05, min(1.0, progress)))
        let effectivePolicy = FocusPulseMotionPolicy(
            reducedMotion: policy.reducedMotion,
            isLowPowerMode: policy.isLowPowerMode,
            isDisplayAsleep: policy.isDisplayAsleep,
            isActive: policy.isActive && !isHiddenOrHasHiddenAncestor && window != nil
        )
        currentPolicy = effectivePolicy

        let newCGColor    = tintColor.cgColor
        let symbolChanged = symbolName != currentSymbolName
        let colorChanged  = newCGColor != currentTintCGColor

        currentSymbolName  = symbolName
        currentTintCGColor = newCGColor

        if !effectivePolicy.isActive || effectivePolicy.isDisplayAsleep {

            cancelAllAnimations()

        } else if effectivePolicy.reducedMotion {

            // Enabling Reduce Motion mid-flight must immediately cancel running spatial springs
            // and keyframes even when progress and beatRevision remain unchanged.
            cancelSpatialAnimations()

        }

        // First render commits exact model values with zero entrance animation so initial snapshots
        // and offscreen fixtures settle deterministically.
        if !hasAppliedInitialState {

            hasAppliedInitialState = true
            currentProgress        = clampedProgress
            currentBeatRevision    = beatRevision

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressLayer.strokeColor = newCGColor
            progressLayer.strokeEnd   = clampedProgress
            pulseLayer.transform      = CATransform3DIdentity
            pulseLayer.opacity        = 1.0
            CATransaction.commit()

            rebuildGlyphImage()
            return

        }

        if colorChanged {

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressLayer.strokeColor = newCGColor
            CATransaction.commit()

        }

        if symbolChanged || colorChanged {

            rebuildGlyphImage()

        }

        let progressDelta = abs(clampedProgress - currentProgress)
        if progressDelta > 0.0005 {

            animateStrokeEnd(to: clampedProgress, policy: effectivePolicy)
            currentProgress = clampedProgress

        }

        if beatRevision != currentBeatRevision {

            currentBeatRevision = beatRevision
            animatePulseBeat(policy: effectivePolicy)

        }

    }

    // MARK: - FocusPulseAnimatableLayerHost

    public func captureLayerSnapshots() -> [FocusPulseLayerSnapshot] {

        let progressKeys   = (progressLayer.animationKeys() ?? []).sorted()
        let progressAnim   = progressLayer.animation(forKey: FocusPulseAnimationKey.ringStrokeEnd)
            ?? progressKeys.first.flatMap { progressLayer.animation(forKey: $0) }
        let progressMaxFPS = progressAnim.map { Int($0.preferredFrameRateRange.maximum.rounded()) }
        let progressPres   = progressLayer.presentation().map { Double($0.strokeEnd) }

        let beatKeys   = (pulseLayer.animationKeys() ?? []).sorted()
        let beatAnim   = pulseLayer.animation(forKey: FocusPulseAnimationKey.ringBeatScale)
            ?? beatKeys.first.flatMap { pulseLayer.animation(forKey: $0) }
        let beatMaxFPS = beatAnim.map { Int($0.preferredFrameRateRange.maximum.rounded()) }
        let beatPres   = pulseLayer.presentation().map { Double($0.transform.m11) }

        return [
            FocusPulseLayerSnapshot(
                layerName: "ring.progress",
                keyPath: "strokeEnd",
                modelValue: Double(progressLayer.strokeEnd),
                presentationValue: progressPres,
                activeAnimationKeys: progressKeys,
                activePreferredMaxFPS: progressMaxFPS,
                activeAnimationClass: progressAnim.map { String(describing: type(of: $0)) },
                activeAnimationFromValue: ((progressAnim as? CABasicAnimation)?.fromValue as? NSNumber)?.doubleValue,
                activeAnimationToValue: ((progressAnim as? CABasicAnimation)?.toValue as? NSNumber)?.doubleValue
            ),
            FocusPulseLayerSnapshot(
                layerName: "ring.beat",
                keyPath: "transform.scale",
                modelValue: Double(pulseLayer.transform.m11),
                presentationValue: beatPres,
                activeAnimationKeys: beatKeys,
                activePreferredMaxFPS: beatMaxFPS,
                activeAnimationClass: beatAnim.map { String(describing: type(of: $0)) }
            )
        ]

    }

    public func cancelAllAnimations() {

        progressLayer.removeAllAnimations()
        pulseLayer.removeAllAnimations()
        glyphLayer.removeAllAnimations()

    }

    private func cancelSpatialAnimations() {

        progressLayer.removeAnimation(forKey: FocusPulseAnimationKey.ringStrokeEnd)
        pulseLayer.removeAnimation(forKey: FocusPulseAnimationKey.ringBeatScale)

    }

    // MARK: - Private Layer Setup & Core Animation

    private func configureLayers() {

        wantsLayer                = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        rootLayer.actions         = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        layer                     = rootLayer

        pulseLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        pulseLayer.actions     = ["bounds": NSNull(), "position": NSNull(), "transform": NSNull(), "opacity": NSNull()]

        trackLayer.fillColor   = NSColor.clear.cgColor
        trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        trackLayer.lineWidth   = 2.6
        trackLayer.lineCap     = .round
        trackLayer.actions     = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]

        progressLayer.fillColor   = NSColor.clear.cgColor
        progressLayer.strokeColor = currentTintCGColor
        progressLayer.lineWidth   = 2.6
        progressLayer.lineCap     = .round
        progressLayer.strokeStart = 0.0
        progressLayer.strokeEnd   = currentProgress
        progressLayer.actions     = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "strokeEnd": NSNull(), "strokeColor": NSNull()]

        glyphLayer.contentsGravity = .resizeAspect
        glyphLayer.actions         = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]

        pulseLayer.addSublayer(trackLayer)
        pulseLayer.addSublayer(progressLayer)
        pulseLayer.addSublayer(glyphLayer)
        rootLayer.addSublayer(pulseLayer)

        updateLayerGeometry()
        rebuildGlyphImage()

    }

    private func updateLayerGeometry() {

        let rect  = bounds
        let scale = window?.backingScaleFactor ?? 2.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        rootLayer.contentsScale     = scale
        pulseLayer.contentsScale    = scale
        trackLayer.contentsScale    = scale
        progressLayer.contentsScale = scale
        glyphLayer.contentsScale    = scale

        pulseLayer.bounds   = rect
        pulseLayer.position = CGPoint(x: rect.midX, y: rect.midY)

        trackLayer.frame    = rect
        progressLayer.frame = rect

        let inset  = (trackLayer.lineWidth / 2.0) + 1.5
        let side   = max(4, min(rect.width, rect.height) - inset * 2.0)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side / 2.0

        // Clockwise arc starting at 12 o'clock (-pi/2 in flipped coordinates).
        let path = CGMutablePath()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: -.pi / 2.0,
            endAngle: 1.5 * .pi,
            clockwise: false
        )
        trackLayer.path    = path
        progressLayer.path = path

        let glyphSide = max(8, side * 0.48)
        glyphLayer.bounds   = CGRect(x: 0, y: 0, width: glyphSide, height: glyphSide)
        glyphLayer.position = center

        CATransaction.commit()

    }

    private func rebuildGlyphImage() {

        let side = max(12, min(bounds.width, bounds.height) * 0.42)
        let config = NSImage.SymbolConfiguration(pointSize: side, weight: .semibold)
            .applying(.init(paletteColors: [NSColor(cgColor: currentTintCGColor) ?? .systemGreen]))

        guard let symbol = NSImage(systemSymbolName: currentSymbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else {

            glyphLayer.contents = nil
            return

        }

        let targetSize = NSSize(width: ceil(side * 2), height: ceil(side * 2))
        let bitmap = NSImage(size: targetSize, flipped: false) { drawRect in
            symbol.draw(in: drawRect)
            return true
        }
        var proposed = NSRect(origin: .zero, size: targetSize)
        glyphLayer.contents = bitmap.cgImage(forProposedRect: &proposed, context: nil, hints: nil)

    }

    private func animateStrokeEnd(to target: CGFloat, policy: FocusPulseMotionPolicy) {

        let hasLiveAnimation = progressLayer.animation(forKey: FocusPulseAnimationKey.ringStrokeEnd) != nil
        let presentationVal  = progressLayer.presentation()?.strokeEnd
        let startValue: CGFloat = (hasLiveAnimation ? presentationVal : nil) ?? progressLayer.strokeEnd
        let retargeted          = hasLiveAnimation && presentationVal != nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.strokeEnd = target
        CATransaction.commit()

        if policy.allowsSpatialAnimation {

            let spring = FocusPulseCAFactory.makeSpring(
                keyPath: "strokeEnd",
                fromValue: startValue,
                toValue: target,
                response: 0.36,
                dampingRatio: 0.82,
                policy: policy
            )
            progressLayer.add(spring, forKey: FocusPulseAnimationKey.ringStrokeEnd)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "ring.progress",
                    animationKey: FocusPulseAnimationKey.ringStrokeEnd,
                    keyPath: "strokeEnd",
                    animationClass: "CASpringAnimation",
                    fromValue: Double(startValue),
                    toValue: Double(target),
                    retargetedFromPresentation: retargeted,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: false
                )
            )

        } else if policy.allowsReducedCrossfade {

            progressLayer.removeAnimation(forKey: FocusPulseAnimationKey.ringStrokeEnd)
            let fade = FocusPulseCAFactory.makeReducedCrossfade(policy: policy)
            progressLayer.add(fade, forKey: FocusPulseAnimationKey.reducedMotionOpacity)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "ring.progress",
                    animationKey: FocusPulseAnimationKey.reducedMotionOpacity,
                    keyPath: "opacity",
                    animationClass: "CABasicAnimation",
                    fromValue: 0.62,
                    toValue: 1.0,
                    retargetedFromPresentation: false,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: true
                )
            )

        } else {

            progressLayer.removeAllAnimations()

        }

    }

    private func animatePulseBeat(policy: FocusPulseMotionPolicy) {

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulseLayer.transform = CATransform3DIdentity
        pulseLayer.opacity   = 1.0
        CATransaction.commit()

        if policy.allowsSpatialAnimation {

            let hadBeat   = pulseLayer.animation(forKey: FocusPulseAnimationKey.ringBeatScale) != nil
            let presScale = pulseLayer.presentation().map { Double($0.transform.m11) } ?? 1.0
            let beat      = FocusPulseCAFactory.makePulseBeatKeyframe(policy: policy)
            if hadBeat {

                // Start interrupted pulse beat seamlessly from the live presentation scale.
                beat.values = [presScale, max(presScale, 1.14), 0.97, 1.0]

            }
            pulseLayer.add(beat, forKey: FocusPulseAnimationKey.ringBeatScale)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "ring.beat",
                    animationKey: FocusPulseAnimationKey.ringBeatScale,
                    keyPath: "transform.scale",
                    animationClass: "CAKeyframeAnimation",
                    fromValue: hadBeat ? presScale : 1.0,
                    toValue: 1.0,
                    retargetedFromPresentation: hadBeat,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: false
                )
            )

        } else if policy.allowsReducedCrossfade {

            pulseLayer.removeAnimation(forKey: FocusPulseAnimationKey.ringBeatScale)
            let fade = FocusPulseCAFactory.makeReducedCrossfade(policy: policy)
            pulseLayer.add(fade, forKey: FocusPulseAnimationKey.reducedMotionOpacity)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "ring.beat",
                    animationKey: FocusPulseAnimationKey.reducedMotionOpacity,
                    keyPath: "opacity",
                    animationClass: "CABasicAnimation",
                    fromValue: 0.62,
                    toValue: 1.0,
                    retargetedFromPresentation: false,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: true
                )
            )

        } else {

            pulseLayer.removeAllAnimations()

        }

    }

}

/// SwiftUI bridge hosting `FocusPulseRingLayerView` for native Core Animation ring rendering.
public struct FocusPulseRingRepresentable: NSViewRepresentable {

    let progress: Double
    let beatRevision: UInt64
    let symbolName: String
    let tintColor: NSColor
    let policy: FocusPulseMotionPolicy
    let inspector: FocusPulseMotionInspector

    public func makeNSView(context: Context) -> FocusPulseRingLayerView {

        let view = FocusPulseRingLayerView(frame: .zero)
        view.apply(
            progress: progress,
            beatRevision: beatRevision,
            symbolName: symbolName,
            tintColor: tintColor,
            policy: policy,
            inspector: inspector
        )
        return view

    }

    public func updateNSView(_ nsView: FocusPulseRingLayerView, context: Context) {

        nsView.apply(
            progress: progress,
            beatRevision: beatRevision,
            symbolName: symbolName,
            tintColor: tintColor,
            policy: policy,
            inspector: inspector
        )

    }

}

// MARK: - Core Animation Sliding Cadence Pill (`CALayer` + `CASpringAnimation`)

/// Layer-hosted AppKit backdrop driving the sliding segmented cadence capsule via explicit
/// `CASpringAnimation` on `position.x` and `bounds.size.width`.
@MainActor
public final class FocusPulseCadencePillLayerView: NSView, FocusPulseAnimatableLayerHost {

    // MARK: - Properties

    public let hostIdentifier = "cadencePill"

    private let rootLayer      = CALayer()
    private let trackLayer     = CALayer()
    private let selectionLayer = CALayer()

    private weak var inspector: FocusPulseMotionInspector?

    private var segmentCount: Int = 3
    private var selectedIndex: Int = 1
    private var accentCGColor: CGColor = NSColor.systemGreen.cgColor
    private var currentPolicy = FocusPulseMotionPolicy(
        reducedMotion: false,
        isLowPowerMode: false,
        isDisplayAsleep: false,
        isActive: true
    )
    private var hasLaidOutOnce = false

    // MARK: - Lifecycle

    public override init(frame frameRect: NSRect) {

        super.init(frame: frameRect)
        configureLayers()

    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {

        fatalError("FocusPulseCadencePillLayerView does not support NSCoder initialization.")

    }

    public override var isFlipped: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {

        super.viewWillMove(toWindow: newWindow)

        if newWindow == nil {

            cancelAllAnimations()
            inspector?.unregister(self)

        } else if let inspector {

            inspector.register(self)

        }

    }

    public override func layout() {

        super.layout()
        layoutLayers(animated: false)

    }

    // MARK: - Public Update API

    /// Updates segment selection, accent color, and motion policy, animating the pill via Core Animation.
    public func apply(
        selectedIndex: Int,
        segmentCount: Int,
        accentColor: NSColor,
        policy: FocusPulseMotionPolicy,
        inspector: FocusPulseMotionInspector?
    ) {

        if self.inspector !== inspector {

            self.inspector?.unregister(self)
            self.inspector = inspector
            inspector?.register(self)

        } else if let inspector {

            inspector.register(self)

        }

        let safeCount = max(1, segmentCount)
        let safeIndex = max(0, min(safeCount - 1, selectedIndex))

        let effectivePolicy = FocusPulseMotionPolicy(
            reducedMotion: policy.reducedMotion,
            isLowPowerMode: policy.isLowPowerMode,
            isDisplayAsleep: policy.isDisplayAsleep,
            isActive: policy.isActive && !isHiddenOrHasHiddenAncestor && window != nil
        )
        currentPolicy = effectivePolicy

        let newCGColor = accentColor.cgColor
        if newCGColor != accentCGColor {

            accentCGColor = newCGColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionLayer.backgroundColor = accentColor.withAlphaComponent(0.32).cgColor
            selectionLayer.borderColor     = accentColor.withAlphaComponent(0.78).cgColor
            CATransaction.commit()

        }

        if !effectivePolicy.isActive || effectivePolicy.isDisplayAsleep {

            cancelAllAnimations()

        } else if effectivePolicy.reducedMotion {

            // Enabling Reduce Motion mid-flight must immediately cancel running spatial springs
            // and keyframes even when progress and beatRevision remain unchanged.
            cancelSpatialAnimations()

        }

        let selectionChanged = safeIndex != self.selectedIndex || safeCount != self.segmentCount
        self.segmentCount    = safeCount
        self.selectedIndex   = safeIndex

        if !hasLaidOutOnce {

            layoutLayers(animated: false)
            return

        }

        if selectionChanged {

            layoutLayers(animated: true)

        }

    }

    // MARK: - FocusPulseAnimatableLayerHost

    public func captureLayerSnapshots() -> [FocusPulseLayerSnapshot] {

        let keys   = (selectionLayer.animationKeys() ?? []).sorted()
        let anim   = selectionLayer.animation(forKey: FocusPulseAnimationKey.cadencePillPositionX)
            ?? keys.first.flatMap { selectionLayer.animation(forKey: $0) }
        let maxFPS = anim.map { Int($0.preferredFrameRateRange.maximum.rounded()) }
        let presX  = selectionLayer.presentation().map { Double($0.position.x) }

        return [
            FocusPulseLayerSnapshot(
                layerName: "cadence.pill",
                keyPath: "position.x",
                modelValue: Double(selectionLayer.position.x),
                presentationValue: presX,
                activeAnimationKeys: keys,
                activePreferredMaxFPS: maxFPS,
                activeAnimationClass: anim.map { String(describing: type(of: $0)) },
                activeAnimationFromValue: ((anim as? CABasicAnimation)?.fromValue as? NSNumber)?.doubleValue,
                activeAnimationToValue: ((anim as? CABasicAnimation)?.toValue as? NSNumber)?.doubleValue
            )
        ]

    }

    public func cancelAllAnimations() {

        selectionLayer.removeAllAnimations()

    }

    private func cancelSpatialAnimations() {

        selectionLayer.removeAnimation(forKey: FocusPulseAnimationKey.cadencePillPositionX)
        selectionLayer.removeAnimation(forKey: FocusPulseAnimationKey.cadencePillWidth)

    }

    // MARK: - Private Layout & Core Animation

    private func configureLayers() {

        wantsLayer                = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        rootLayer.actions         = ["bounds": NSNull(), "position": NSNull()]
        layer                     = rootLayer

        trackLayer.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        // Full-capsule corners (`cornerRadius == height / 2`) use `.circular` to avoid continuous-curve border seams.
        trackLayer.cornerCurve     = .circular
        trackLayer.actions         = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]

        selectionLayer.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.32).cgColor
        selectionLayer.borderColor     = NSColor.systemGreen.withAlphaComponent(0.78).cgColor
        selectionLayer.borderWidth     = 0.75
        selectionLayer.cornerCurve     = .circular
        selectionLayer.actions         = [
            "bounds": NSNull(),
            "position": NSNull(),
            "cornerRadius": NSNull(),
            "backgroundColor": NSNull(),
            "borderColor": NSNull(),
            "opacity": NSNull()
        ]

        trackLayer.addSublayer(selectionLayer)
        rootLayer.addSublayer(trackLayer)

    }

    private func layoutLayers(animated: Bool) {

        let rect = bounds
        guard rect.width > 8, rect.height > 4 else { return }

        let scale: CGFloat = window?.backingScaleFactor ?? 2.0
        let inset: CGFloat = 3.0
        let gap: CGFloat   = 6.0
        let usableWidth    = max(1, rect.width - inset * 2.0 - gap * CGFloat(max(0, segmentCount - 1)))
        let segWidth       = usableWidth / CGFloat(segmentCount)
        let segHeight      = max(4, rect.height - inset * 2.0)
        let targetOriginX  = inset + CGFloat(selectedIndex) * (segWidth + gap)
        let targetPosX     = targetOriginX + segWidth / 2.0
        let targetPosY     = rect.height / 2.0

        let hasLivePosAnim = selectionLayer.animation(forKey: FocusPulseAnimationKey.cadencePillPositionX) != nil
        let presPosX       = selectionLayer.presentation()?.position.x
        let startPosX      = (hasLivePosAnim ? presPosX : nil) ?? selectionLayer.position.x
        let retargeted     = hasLivePosAnim && presPosX != nil

        let hasLiveWidthAnim = selectionLayer.animation(forKey: FocusPulseAnimationKey.cadencePillWidth) != nil
        let presWidth        = selectionLayer.presentation()?.bounds.size.width
        let startWidth       = (hasLiveWidthAnim ? presWidth : nil) ?? selectionLayer.bounds.size.width

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        rootLayer.contentsScale      = scale
        trackLayer.contentsScale     = scale
        selectionLayer.contentsScale = scale

        trackLayer.frame        = rect
        trackLayer.cornerRadius = rect.height / 2.0

        selectionLayer.bounds       = CGRect(x: 0, y: 0, width: segWidth, height: segHeight)
        selectionLayer.position     = CGPoint(x: targetPosX, y: targetPosY)
        selectionLayer.cornerRadius = segHeight / 2.0
        selectionLayer.opacity      = 1.0

        CATransaction.commit()

        let wasLaidOut = hasLaidOutOnce
        hasLaidOutOnce = true

        guard animated, wasLaidOut else { return }

        if currentPolicy.allowsSpatialAnimation {

            let posSpring = FocusPulseCAFactory.makeSpring(
                keyPath: "position.x",
                fromValue: startPosX,
                toValue: targetPosX,
                response: 0.30,
                dampingRatio: 0.84,
                policy: currentPolicy
            )
            selectionLayer.add(posSpring, forKey: FocusPulseAnimationKey.cadencePillPositionX)

            if abs(segWidth - startWidth) > 0.5 {

                let widthSpring = FocusPulseCAFactory.makeSpring(
                    keyPath: "bounds.size.width",
                    fromValue: startWidth,
                    toValue: segWidth,
                    response: 0.30,
                    dampingRatio: 0.84,
                    policy: currentPolicy
                )
                selectionLayer.add(widthSpring, forKey: FocusPulseAnimationKey.cadencePillWidth)

            }

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "cadence.pill",
                    animationKey: FocusPulseAnimationKey.cadencePillPositionX,
                    keyPath: "position.x",
                    animationClass: "CASpringAnimation",
                    fromValue: Double(startPosX),
                    toValue: Double(targetPosX),
                    retargetedFromPresentation: retargeted,
                    preferredMaxFPS: currentPolicy.preferredMaxFPS,
                    reducedMotion: false
                )
            )

        } else if currentPolicy.allowsReducedCrossfade {

            selectionLayer.removeAnimation(forKey: FocusPulseAnimationKey.cadencePillPositionX)
            selectionLayer.removeAnimation(forKey: FocusPulseAnimationKey.cadencePillWidth)
            let fade = FocusPulseCAFactory.makeReducedCrossfade(policy: currentPolicy)
            selectionLayer.add(fade, forKey: FocusPulseAnimationKey.reducedMotionOpacity)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "cadence.pill",
                    animationKey: FocusPulseAnimationKey.reducedMotionOpacity,
                    keyPath: "opacity",
                    animationClass: "CABasicAnimation",
                    fromValue: 0.62,
                    toValue: 1.0,
                    retargetedFromPresentation: false,
                    preferredMaxFPS: currentPolicy.preferredMaxFPS,
                    reducedMotion: true
                )
            )

        } else {

            selectionLayer.removeAllAnimations()

        }

    }

}

/// SwiftUI bridge hosting `FocusPulseCadencePillLayerView` behind accessible native cadence buttons.
public struct FocusPulseCadencePillRepresentable: NSViewRepresentable {

    let selectedIndex: Int
    let segmentCount: Int
    let accentColor: NSColor
    let policy: FocusPulseMotionPolicy
    let inspector: FocusPulseMotionInspector

    public func makeNSView(context: Context) -> FocusPulseCadencePillLayerView {

        let view = FocusPulseCadencePillLayerView(frame: .zero)
        view.apply(
            selectedIndex: selectedIndex,
            segmentCount: segmentCount,
            accentColor: accentColor,
            policy: policy,
            inspector: inspector
        )
        return view

    }

    public func updateNSView(_ nsView: FocusPulseCadencePillLayerView, context: Context) {

        nsView.apply(
            selectedIndex: selectedIndex,
            segmentCount: segmentCount,
            accentColor: accentColor,
            policy: policy,
            inspector: inspector
        )

    }

}

// MARK: - Core Animation Intensity Meter Bar (`CALayer` + `CASpringAnimation`)

/// Layer-hosted AppKit meter bar animating `transform.scale.x` on a leading-anchored `CALayer`
/// via explicit `CASpringAnimation` without layout thrash or animated gradient fills.
@MainActor
public final class FocusPulseMeterBarLayerView: NSView, FocusPulseAnimatableLayerHost {

    // MARK: - Properties

    public let hostIdentifier = "meterBar"

    private let rootLayer  = CALayer()
    private let trackLayer = CALayer()
    private let fillLayer  = CALayer()

    private weak var inspector: FocusPulseMotionInspector?

    private var currentProgress: CGFloat = 0.25
    private var accentCGColor: CGColor = NSColor.systemGreen.cgColor
    private var currentPolicy = FocusPulseMotionPolicy(
        reducedMotion: false,
        isLowPowerMode: false,
        isDisplayAsleep: false,
        isActive: true
    )
    private var hasAppliedInitialState = false

    // MARK: - Lifecycle

    public override init(frame frameRect: NSRect) {

        super.init(frame: frameRect)
        configureLayers()

    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {

        fatalError("FocusPulseMeterBarLayerView does not support NSCoder initialization.")

    }

    public override var isFlipped: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {

        super.viewWillMove(toWindow: newWindow)

        if newWindow == nil {

            cancelAllAnimations()
            inspector?.unregister(self)

        } else if let inspector {

            inspector.register(self)

        }

    }

    public override func layout() {

        super.layout()
        updateLayerGeometry()

    }

    // MARK: - Public Update API

    /// Updates target meter fill progress, accent color, and motion policy.
    public func apply(
        progress: Double,
        accentColor: NSColor,
        policy: FocusPulseMotionPolicy,
        inspector: FocusPulseMotionInspector?
    ) {

        if self.inspector !== inspector {

            self.inspector?.unregister(self)
            self.inspector = inspector
            inspector?.register(self)

        } else if let inspector {

            inspector.register(self)

        }

        let clampedProgress = CGFloat(max(0.06, min(1.0, progress)))
        let effectivePolicy = FocusPulseMotionPolicy(
            reducedMotion: policy.reducedMotion,
            isLowPowerMode: policy.isLowPowerMode,
            isDisplayAsleep: policy.isDisplayAsleep,
            isActive: policy.isActive && !isHiddenOrHasHiddenAncestor && window != nil
        )
        currentPolicy = effectivePolicy

        let newCGColor = accentColor.cgColor
        if newCGColor != accentCGColor {

            accentCGColor = newCGColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.backgroundColor = newCGColor
            CATransaction.commit()

        }

        if !effectivePolicy.isActive || effectivePolicy.isDisplayAsleep {

            cancelAllAnimations()

        } else if effectivePolicy.reducedMotion {

            // Enabling Reduce Motion mid-flight must immediately cancel running spatial springs
            // and keyframes even when progress and beatRevision remain unchanged.
            cancelSpatialAnimations()

        }

        if !hasAppliedInitialState {

            hasAppliedInitialState = true
            currentProgress        = clampedProgress

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.transform = CATransform3DMakeScale(clampedProgress, 1.0, 1.0)
            fillLayer.opacity   = 1.0
            CATransaction.commit()
            return

        }

        if abs(clampedProgress - currentProgress) > 0.0005 {

            animateFillScale(to: clampedProgress, policy: effectivePolicy)
            currentProgress = clampedProgress

        }

    }

    // MARK: - FocusPulseAnimatableLayerHost

    public func captureLayerSnapshots() -> [FocusPulseLayerSnapshot] {

        let keys       = (fillLayer.animationKeys() ?? []).sorted()
        let anim       = fillLayer.animation(forKey: FocusPulseAnimationKey.meterFillScaleX)
            ?? keys.first.flatMap { fillLayer.animation(forKey: $0) }
        let maxFPS     = anim.map { Int($0.preferredFrameRateRange.maximum.rounded()) }
        let presScaleX = fillLayer.presentation().map { Double($0.transform.m11) }

        return [
            FocusPulseLayerSnapshot(
                layerName: "meter.fill",
                keyPath: "transform.scale.x",
                modelValue: Double(fillLayer.transform.m11),
                presentationValue: presScaleX,
                activeAnimationKeys: keys,
                activePreferredMaxFPS: maxFPS,
                activeAnimationClass: anim.map { String(describing: type(of: $0)) },
                activeAnimationFromValue: ((anim as? CABasicAnimation)?.fromValue as? NSNumber)?.doubleValue,
                activeAnimationToValue: ((anim as? CABasicAnimation)?.toValue as? NSNumber)?.doubleValue
            )
        ]

    }

    public func cancelAllAnimations() {

        fillLayer.removeAllAnimations()

    }

    private func cancelSpatialAnimations() {

        fillLayer.removeAnimation(forKey: FocusPulseAnimationKey.meterFillScaleX)

    }

    // MARK: - Private Setup & Animation

    private func configureLayers() {

        wantsLayer                = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        rootLayer.actions         = ["bounds": NSNull(), "position": NSNull()]
        layer                     = rootLayer

        trackLayer.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        trackLayer.cornerCurve     = .circular
        trackLayer.masksToBounds   = true
        trackLayer.actions         = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]

        // Anchor on the leading edge so transform.scale.x grows monotonically left-to-right on
        // the Core Animation render server without dirtying bounds or triggering layout passes.
        fillLayer.anchorPoint     = CGPoint(x: 0.0, y: 0.5)
        fillLayer.backgroundColor = accentCGColor
        fillLayer.cornerCurve     = .circular
        fillLayer.actions         = [
            "bounds": NSNull(),
            "position": NSNull(),
            "transform": NSNull(),
            "cornerRadius": NSNull(),
            "backgroundColor": NSNull(),
            "opacity": NSNull()
        ]

        trackLayer.addSublayer(fillLayer)
        rootLayer.addSublayer(trackLayer)
        updateLayerGeometry()

    }

    private func updateLayerGeometry() {

        let rect  = bounds
        let scale = window?.backingScaleFactor ?? 2.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        rootLayer.contentsScale  = scale
        trackLayer.contentsScale = scale
        fillLayer.contentsScale  = scale

        trackLayer.frame        = rect
        trackLayer.cornerRadius = rect.height / 2.0

        fillLayer.bounds       = CGRect(x: 0, y: 0, width: rect.width, height: rect.height)
        fillLayer.position     = CGPoint(x: 0, y: rect.midY)
        fillLayer.cornerRadius = rect.height / 2.0

        CATransaction.commit()

    }

    private func animateFillScale(to target: CGFloat, policy: FocusPulseMotionPolicy) {

        let hasLiveAnim = fillLayer.animation(forKey: FocusPulseAnimationKey.meterFillScaleX) != nil
        let presScale   = fillLayer.presentation().map { CGFloat($0.transform.m11) }
        let startScale  = (hasLiveAnim ? presScale : nil) ?? CGFloat(fillLayer.transform.m11)
        let retargeted  = hasLiveAnim && presScale != nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.transform = CATransform3DMakeScale(target, 1.0, 1.0)
        fillLayer.opacity   = 1.0
        CATransaction.commit()

        if policy.allowsSpatialAnimation {

            let spring = FocusPulseCAFactory.makeSpring(
                keyPath: "transform.scale.x",
                fromValue: startScale,
                toValue: target,
                response: 0.34,
                dampingRatio: 0.86,
                policy: policy
            )
            fillLayer.add(spring, forKey: FocusPulseAnimationKey.meterFillScaleX)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "meter.fill",
                    animationKey: FocusPulseAnimationKey.meterFillScaleX,
                    keyPath: "transform.scale.x",
                    animationClass: "CASpringAnimation",
                    fromValue: Double(startScale),
                    toValue: Double(target),
                    retargetedFromPresentation: retargeted,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: false
                )
            )

        } else if policy.allowsReducedCrossfade {

            fillLayer.removeAnimation(forKey: FocusPulseAnimationKey.meterFillScaleX)
            let fade = FocusPulseCAFactory.makeReducedCrossfade(policy: policy)
            fillLayer.add(fade, forKey: FocusPulseAnimationKey.reducedMotionOpacity)

            inspector?.record(
                FocusPulseAnimationEvent(
                    layerName: "meter.fill",
                    animationKey: FocusPulseAnimationKey.reducedMotionOpacity,
                    keyPath: "opacity",
                    animationClass: "CABasicAnimation",
                    fromValue: 0.62,
                    toValue: 1.0,
                    retargetedFromPresentation: false,
                    preferredMaxFPS: policy.preferredMaxFPS,
                    reducedMotion: true
                )
            )

        } else {

            fillLayer.removeAllAnimations()

        }

    }

}

/// SwiftUI bridge hosting `FocusPulseMeterBarLayerView`.
public struct FocusPulseMeterBarRepresentable: NSViewRepresentable {

    let progress: Double
    let accentColor: NSColor
    let policy: FocusPulseMotionPolicy
    let inspector: FocusPulseMotionInspector

    public func makeNSView(context: Context) -> FocusPulseMeterBarLayerView {

        let view = FocusPulseMeterBarLayerView(frame: .zero)
        view.apply(
            progress: progress,
            accentColor: accentColor,
            policy: policy,
            inspector: inspector
        )
        return view

    }

    public func updateNSView(_ nsView: FocusPulseMeterBarLayerView, context: Context) {

        nsView.apply(
            progress: progress,
            accentColor: accentColor,
            policy: policy,
            inspector: inspector
        )

    }

}
