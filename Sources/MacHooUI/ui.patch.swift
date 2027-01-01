import Foundation

// MARK: - Keyed Node Patch

/// Represents a surgical replacement targeting a single `.keyed(id:child:)` node inside an active surface tree.
///
/// Applying a patch replaces only the child inside the matching `.keyed` wrapper while keeping the
/// outer key intact so subsequent patches continue to address the same node and host views preserve
/// scroll position and input focus.
public struct MacHooNodePatch: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifier of the `.keyed(id:child:)` node to update.
    public let targetNodeID: String

    /// Replacement subtree installed inside the targeted `.keyed` node.
    public let replacement: MacHooViewNode

    // MARK: - Initialization

    /// Creates a keyed node replacement patch.
    ///
    /// - Parameters:
    ///   - targetNodeID: Identifier matching an existing `.keyed(id:child:)` wrapper in the target tree.
    ///   - replacement: New subtree installed as the keyed node's child.
    public init(targetNodeID: String, replacement: MacHooViewNode) {

        self.targetNodeID = targetNodeID
        self.replacement  = replacement

    }

    // MARK: - Validation

    /// Validates the target identifier and replacement subtree independently of any host tree.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `targetNodeID` or `replacement` is invalid.
    public func validate() throws(MacHooUIValidationError) {

        try MacHooViewNode.validateIdentifier(targetNodeID, field: "patch targetNodeID")
        try replacement.validateTree()

    }

}

// MARK: - Tree Application

extension MacHooViewNode {

    /// Applies an atomic batch of keyed node replacements and validates the resulting tree.
    ///
    /// Rejects empty or oversized batches, duplicate target IDs, missing or shadowed targets, and any
    /// post-patch tree that violates `MacHooUIValidationLimits`.
    ///
    /// - Parameter patches: Ordered non-empty batch of replacements capped at `MacHooUIValidationLimits.maxPatchesPerBatch`.
    ///
    /// - Returns: A validated `MacHooViewNode` tree containing every patch in the batch.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if validation fails before or after patching.
    public func applying(patches: [MacHooNodePatch]) throws(MacHooUIValidationError) -> MacHooViewNode {

        guard !patches.isEmpty, patches.count <= MacHooUIValidationLimits.maxPatchesPerBatch else {

            throw .invalidPayload(
                reason: "Patch batch must contain 1...\(MacHooUIValidationLimits.maxPatchesPerBatch) entries."
            )

        }

        var patchMap: [String: MacHooViewNode] = [:]
        patchMap.reserveCapacity(patches.count)

        for patch in patches {

            try patch.validate()
            guard patchMap[patch.targetNodeID] == nil else {

                throw .invalidPayload(reason: "Duplicate targetNodeID '\(patch.targetNodeID)' in patch batch.")

            }
            patchMap[patch.targetNodeID] = patch.replacement

        }

        var matched = Set<String>()
        let updated = applyRecursive(patchMap: patchMap, matched: &matched)

        // All-or-nothing batch semantics: a missing ID—or a child key shadowed by a parent patch in
        // the same batch—aborts the entire update instead of half-mutating the rendered surface.
        if matched.count != patchMap.count {

            let missing = patchMap.keys.filter { !matched.contains($0) }.sorted().joined(separator: ", ")
            throw .invalidPayload(reason: "Patch targetNodeID not found in surface: \(missing).")

        }

        // Re-validate the merged tree even though every patch validated solo: a legal depth-10 patch
        // slotted into depth 4 blows past maxDepth, and a replacement can still collide with sibling keys.
        try updated.validateTree()
        return updated

    }

    // MARK: - Private Helpers

    private func applyRecursive(
        patchMap: [String: MacHooViewNode],
        matched: inout Set<String>
    ) -> MacHooViewNode {

        switch self {

        case .binding(let spec, let content, let alternate):
            return .binding(
                spec: spec,
                content: content?.applyRecursive(patchMap: patchMap, matched: &matched),
                alternate: alternate?.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .keyed(let id, let child):
            if let replacement = patchMap[id] {

                matched.insert(id)
                // Callers routinely pass the output of a `.keyed(id)` builder helper straight into a patch;
                // strip the redundant wrapper so post-patch validateTree() doesn't choke on duplicate keys.
                // Intentionally stops recursing here so overlapping ancestor+descendant patches fail loudly above.
                if case .keyed(let innerID, let innerChild) = replacement, innerID == id {

                    return .keyed(id: id, child: innerChild)

                }
                return .keyed(id: id, child: replacement)

            }
            return .keyed(id: id, child: child.applyRecursive(patchMap: patchMap, matched: &matched))

        case .vstack(let spacing, let alignment, let children):
            return .vstack(
                spacing: spacing,
                alignment: alignment,
                children: children.map { $0.applyRecursive(patchMap: patchMap, matched: &matched) }
            )

        case .hstack(let spacing, let alignment, let children):
            return .hstack(
                spacing: spacing,
                alignment: alignment,
                children: children.map { $0.applyRecursive(patchMap: patchMap, matched: &matched) }
            )

        case .zstack(let alignment, let children):
            return .zstack(
                alignment: alignment,
                children: children.map { $0.applyRecursive(patchMap: patchMap, matched: &matched) }
            )

        case .grid(let columns, let spacing, let children):
            return .grid(
                columns: columns,
                spacing: spacing,
                children: children.map { $0.applyRecursive(patchMap: patchMap, matched: &matched) }
            )

        case .glassCard(let cornerRadius, let padding, let accentHex, let child):
            return .glassCard(
                cornerRadius: cornerRadius,
                padding: padding,
                accentHex: accentHex,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .cameraKeepoutRow(let leading, let centerBelowCamera, let trailing):
            return .cameraKeepoutRow(
                leading: leading?.applyRecursive(patchMap: patchMap, matched: &matched),
                centerBelowCamera: centerBelowCamera?.applyRecursive(patchMap: patchMap, matched: &matched),
                trailing: trailing?.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .scroll(let axis, let maxHeight, let child):
            return .scroll(
                axis: axis,
                maxHeight: maxHeight,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .padded(let top, let leading, let bottom, let trailing, let child):
            return .padded(
                top: top,
                leading: leading,
                bottom: bottom,
                trailing: trailing,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .disclosure(let id, let title, let symbolName, let isExpanded, let actionID, let child):
            return .disclosure(
                id: id,
                title: title,
                symbolName: symbolName,
                isExpanded: isExpanded,
                actionID: actionID,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .animated(let hint, let child):
            return .animated(hint: hint, child: child.applyRecursive(patchMap: patchMap, matched: &matched))

        case .styled(
            let minWidth, let maxWidth, let minHeight, let maxHeight,
            let opacity, let cornerRadius, let background, let border,
            let borderWidth, let clipped, let child
        ):
            return .styled(
                minWidth: minWidth,
                maxWidth: maxWidth,
                minHeight: minHeight,
                maxHeight: maxHeight,
                opacity: opacity,
                cornerRadius: cornerRadius,
                background: background,
                border: border,
                borderWidth: borderWidth,
                clipped: clipped,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .hoverOverlay(let scrimOpacity, let transition, let content, let overlay):
            return .hoverOverlay(
                scrimOpacity: scrimOpacity,
                transition: transition,
                content: content.applyRecursive(patchMap: patchMap, matched: &matched),
                overlay: overlay.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .presentation(let style, let child, let detail):
            return .presentation(
                style: style,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched),
                detail: detail?.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        case .contextMenu(let items, let child):
            return .contextMenu(
                items: items,
                child: child.applyRecursive(patchMap: patchMap, matched: &matched)
            )

        // Exhaustive leaf enumeration instead of `default:`—forces a compile error the instant someone
        // adds a new container node to MacHooViewNode so patches never silently skip traversing it.
        case .text, .symbol, .badge, .progress, .gauge, .sparkline, .image, .button, .toggle,
             .slider, .picker, .textField, .dropZone, .divider, .spacer, .liveTimer, .waveform,
             .activityRings, .appIcon, .filePreview, .segmented, .secureField, .textArea,
             .stepper, .markdown, .copyableCode, .timedLyrics, .localizedText,
             .mediaArtwork, .mediaProgress, .link, .colorPicker, .datePicker:
            return self

        }

    }

}
