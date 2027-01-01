import AppKit
import FocusPulseExtension
import Foundation
import QuartzCore
import Testing

/// Verifies explicit Core Animation configuration, layer key attachment, mid-flight retargeting,
/// cancellation, Low Power Mode frame-rate policy, Display Sleep, Reduce Motion, and teardown cleanup.
@Suite("FocusPulse Core Animation")
@MainActor
struct FocusPulseMotionTests {

    @Test("Builds explicit CASpringAnimation, CAKeyframeAnimation, and Reduced Motion CABasicAnimation with power-aware frame rates")
    func coreAnimationFactoryContracts() {

        let normalPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: false,
            isDisplayAsleep: false,
            isActive: true
        )
        let lowPowerPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: true,
            isDisplayAsleep: false,
            isActive: true
        )

        let normalSpring = FocusPulseCAFactory.makeSpring(
            keyPath: "strokeEnd",
            fromValue: CGFloat(0.2),
            toValue: CGFloat(0.8),
            response: 0.36,
            dampingRatio: 0.82,
            policy: normalPolicy
        )
        #expect(normalSpring.keyPath == "strokeEnd")
        #expect(normalSpring.stiffness > 0)
        #expect(normalSpring.damping > 0)
        #expect(normalSpring.duration > 0)
        #expect(normalSpring.isRemovedOnCompletion)
        #expect(Int(normalSpring.preferredFrameRateRange.maximum.rounded()) == 120)

        let lowPowerSpring = FocusPulseCAFactory.makeSpring(
            keyPath: "transform.scale.x",
            fromValue: CGFloat(0.3),
            toValue: CGFloat(0.9),
            response: 0.34,
            dampingRatio: 0.86,
            policy: lowPowerPolicy
        )
        #expect(Int(lowPowerSpring.preferredFrameRateRange.maximum.rounded()) == 60)

        let beat = FocusPulseCAFactory.makePulseBeatKeyframe(policy: normalPolicy)
        #expect(beat.keyPath == "transform.scale")
        #expect(beat.duration > 0)
        #expect(beat.repeatCount == 0)
        #expect((beat.values?.last as? Double) == 1.0)

        let reduced = FocusPulseCAFactory.makeReducedCrossfade(policy: normalPolicy)
        #expect(reduced.keyPath == "opacity")
        #expect(reduced.duration > 0 && reduced.duration <= 0.2)

    }

    @Test("Attaches explicit CA animations on live CALayer/CAShapeLayer, respects Reduce Motion, Low Power, Display Sleep, cancel, and window detach")
    func nativeLayerLifecycleAndGating() {

        // Ensure AppKit's shared NSApplication singleton is initialized before constructing an
        // NSWindow inside SwiftPM's headless test runner process.
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let inspector = FocusPulseMotionInspector()
        let window    = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // AppKit defaults `isReleasedWhenClosed` to `true`, which double-releases ARC-owned windows on `close()`.
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        container.wantsLayer = true
        window.contentView   = container

        let ringView = FocusPulseRingLayerView(frame: NSRect(x: 8, y: 8, width: 36, height: 36))
        let pillView = FocusPulseCadencePillLayerView(frame: NSRect(x: 8, y: 52, width: 300, height: 28))
        let barView  = FocusPulseMeterBarLayerView(frame: NSRect(x: 8, y: 90, width: 300, height: 6))

        container.addSubview(ringView)
        container.addSubview(pillView)
        container.addSubview(barView)

        let normalPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: false,
            isDisplayAsleep: false,
            isActive: true
        )

        // Initial commit sets model state without spurious entrance animations.
        ringView.apply(progress: 0.25, beatRevision: 0, symbolName: "scope", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 0, segmentCount: 3, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        barView.apply(progress: 0.25, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        container.layoutSubtreeIfNeeded()
        CATransaction.flush()
        #expect(inspector.totalActiveAnimationCount == 0)

        // Trigger explicit CASpringAnimation + CAKeyframeAnimation transitions.
        ringView.apply(progress: 0.85, beatRevision: 1, symbolName: "waveform.path.ecg", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 2, segmentCount: 3, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        barView.apply(progress: 0.85, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        CATransaction.flush()

        let activeSnapshots = inspector.captureAllSnapshots()
        let activeKeys      = Set(activeSnapshots.flatMap(\.activeAnimationKeys))
        #expect(activeKeys.contains(FocusPulseAnimationKey.ringStrokeEnd))
        #expect(activeKeys.contains(FocusPulseAnimationKey.ringBeatScale))
        #expect(activeKeys.contains(FocusPulseAnimationKey.cadencePillPositionX))
        #expect(activeKeys.contains(FocusPulseAnimationKey.meterFillScaleX))

        let ringModelBeforeCancel = activeSnapshots.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? 0
        #expect(abs(ringModelBeforeCancel - 0.85) < 0.001)

        // Explicit cancellation clears all animation keys while preserving exact model targets.
        inspector.cancelAllAnimations()
        CATransaction.flush()
        #expect(inspector.totalActiveAnimationCount == 0)
        let ringModelAfterCancel = inspector.captureAllSnapshots()
            .first(where: { $0.layerName == "ring.progress" })?.modelValue ?? 0
        #expect(abs(ringModelAfterCancel - 0.85) < 0.001)

        // Reduce Motion suppresses all spatial CA keys and uses opacity crossfade only.
        inspector.resetEvents()
        let reducedPolicy = FocusPulseMotionPolicy(
            reducedMotion: true,
            isLowPowerMode: false,
            isDisplayAsleep: false,
            isActive: true
        )
        ringView.apply(progress: 0.45, beatRevision: 2, symbolName: "scope", tintColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 0, segmentCount: 3, accentColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        barView.apply(progress: 0.45, accentColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        CATransaction.flush()

        let reducedKeys = Set(inspector.recordedEvents.map(\.animationKey))
        #expect(reducedKeys.isDisjoint(with: FocusPulseAnimationKey.spatialKeys))
        #expect(reducedKeys.contains(FocusPulseAnimationKey.reducedMotionOpacity))

        // Low Power Mode clamps preferredFrameRateRange maximum to 60 Hz.
        inspector.resetEvents()
        let lowPowerPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: true,
            isDisplayAsleep: false,
            isActive: true
        )
        ringView.apply(progress: 0.90, beatRevision: 3, symbolName: "waveform.path.ecg", tintColor: .systemGreen, policy: lowPowerPolicy, inspector: inspector)
        CATransaction.flush()
        let recordedMaxFPS = inspector.recordedEvents
            .first(where: { $0.animationKey == FocusPulseAnimationKey.ringStrokeEnd })?
            .preferredMaxFPS
        #expect(recordedMaxFPS == 60)

        // Display Sleep immediately cancels existing animations and blocks new ones.
        inspector.resetEvents()
        let sleepPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: false,
            isDisplayAsleep: true,
            isActive: true
        )
        ringView.apply(progress: 0.30, beatRevision: 4, symbolName: "scope", tintColor: .systemGreen, policy: sleepPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 1, segmentCount: 3, accentColor: .systemGreen, policy: sleepPolicy, inspector: inspector)
        barView.apply(progress: 0.30, accentColor: .systemGreen, policy: sleepPolicy, inspector: inspector)
        CATransaction.flush()
        #expect(inspector.totalActiveAnimationCount == 0)
        #expect(inspector.recordedEvents.isEmpty)

        // Re-arm an animation then detach from the window; teardown must remove all active animations.
        ringView.apply(progress: 0.72, beatRevision: 5, symbolName: "waveform.path.ecg", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        CATransaction.flush()
        #expect(inspector.totalActiveAnimationCount > 0)

        ringView.removeFromSuperview()
        pillView.removeFromSuperview()
        barView.removeFromSuperview()
        window.contentView = nil
        window.close()
        CATransaction.flush()
        #expect(inspector.totalActiveAnimationCount == 0)

    }

    @Test("Cancels all running spatial CA keys immediately when Reduce Motion turns on mid-flight without changing targets")
    func reduceMotionMidFlightCancelsAllSpatialKeys() {

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let inspector = FocusPulseMotionInspector()
        let window    = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        container.wantsLayer = true
        window.contentView   = container

        let ringView = FocusPulseRingLayerView(frame: NSRect(x: 8, y: 8, width: 36, height: 36))
        let pillView = FocusPulseCadencePillLayerView(frame: NSRect(x: 8, y: 52, width: 300, height: 28))
        let barView  = FocusPulseMeterBarLayerView(frame: NSRect(x: 8, y: 90, width: 300, height: 6))
        container.addSubview(ringView)
        container.addSubview(pillView)
        container.addSubview(barView)

        let normalPolicy = FocusPulseMotionPolicy(
            reducedMotion: false,
            isLowPowerMode: false,
            isDisplayAsleep: false,
            isActive: true
        )
        ringView.apply(progress: 0.25, beatRevision: 0, symbolName: "scope", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 0, segmentCount: 3, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        barView.apply(progress: 0.25, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        container.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // Start all 4 spatial animations.
        ringView.apply(progress: 0.85, beatRevision: 1, symbolName: "waveform.path.ecg", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 2, segmentCount: 3, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        barView.apply(progress: 0.85, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        CATransaction.flush()

        let expectedPillX = pillView.captureLayerSnapshots().first?.modelValue ?? 0
        let beforeKeys = Set(
            (ringView.captureLayerSnapshots() + pillView.captureLayerSnapshots() + barView.captureLayerSnapshots())
                .flatMap(\.activeAnimationKeys)
        )
        #expect(beforeKeys.contains(FocusPulseAnimationKey.ringStrokeEnd))
        #expect(beforeKeys.contains(FocusPulseAnimationKey.ringBeatScale))
        #expect(beforeKeys.contains(FocusPulseAnimationKey.cadencePillPositionX))
        #expect(beforeKeys.contains(FocusPulseAnimationKey.meterFillScaleX))

        // Toggle ONLY Reduce Motion with identical progress, beatRevision, and selectedIndex (no manual cancel).
        let reducedPolicy = FocusPulseMotionPolicy(
            reducedMotion: true,
            isLowPowerMode: false,
            isDisplayAsleep: false,
            isActive: true
        )
        ringView.apply(progress: 0.85, beatRevision: 1, symbolName: "waveform.path.ecg", tintColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 2, segmentCount: 3, accentColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        barView.apply(progress: 0.85, accentColor: .systemGreen, policy: reducedPolicy, inspector: inspector)
        CATransaction.flush()

        let directSnapshots = ringView.captureLayerSnapshots() + pillView.captureLayerSnapshots() + barView.captureLayerSnapshots()
        let remainingSpatial = Set(directSnapshots.flatMap(\.activeAnimationKeys))
            .intersection(FocusPulseAnimationKey.spatialKeys)
        #expect(remainingSpatial.isEmpty)

        // Final model values must remain exact on every layer.
        #expect(abs((directSnapshots.first(where: { $0.layerName == "ring.progress" })?.modelValue ?? 0) - 0.85) < 0.001)
        #expect(abs((directSnapshots.first(where: { $0.layerName == "ring.beat" })?.modelValue ?? 0) - 1.0) < 0.001)
        #expect(abs((directSnapshots.first(where: { $0.layerName == "cadence.pill" })?.modelValue ?? 0) - expectedPillX) < 0.01)
        #expect(abs((directSnapshots.first(where: { $0.layerName == "meter.fill" })?.modelValue ?? 0) - 0.85) < 0.001)

        // Also verify direct strong-reference cleanup on detach (never relying on an emptied registry).
        ringView.apply(progress: 0.35, beatRevision: 2, symbolName: "scope", tintColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        pillView.apply(selectedIndex: 0, segmentCount: 3, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        barView.apply(progress: 0.35, accentColor: .systemGreen, policy: normalPolicy, inspector: inspector)
        CATransaction.flush()

        let activeBeforeDetach = (ringView.captureLayerSnapshots() + pillView.captureLayerSnapshots() + barView.captureLayerSnapshots())
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeBeforeDetach >= 4)

        ringView.removeFromSuperview()
        pillView.removeFromSuperview()
        barView.removeFromSuperview()
        window.contentView = nil
        window.close()
        CATransaction.flush()

        let activeAfterDetachDirect = (ringView.captureLayerSnapshots() + pillView.captureLayerSnapshots() + barView.captureLayerSnapshots())
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeAfterDetachDirect == 0)

    }

}
