import Foundation

// MARK: - Composite Templates

/// Provides high-level declarative layout templates composed from standard `MacHooViewNode` primitives.
///
/// Each template produces a hierarchy with camera-cutout-safe structure while delegating all visual
/// material, typography, and motion styling to the host.
public enum MacHooTemplates {

    // MARK: - Status & Metric Displays

    /// Builds a compact metric card with an optional SF Symbol, label, headline value, and subtitle.
    ///
    /// When `id` is supplied, only the numeric value node is keyed so partial `MacHooNodePatch` updates
    /// refresh telemetry without rebuilding the surrounding glass card.
    ///
    /// - Parameters:
    ///   - id: Optional stable key applied to the value text node for surgical patching. Defaults to `nil`.
    ///   - title: Short metric label displayed in the header row.
    ///   - value: Primary metric reading rendered in `.title` style.
    ///   - subtitle: Optional secondary note rendered beneath `value`. Defaults to `nil`.
    ///   - symbolName: Optional SF Symbol name placed before `title`. Defaults to `nil`.
    ///   - accentHex: Optional 6- or 8-digit hex tint applied to the card border and symbol. Defaults to `nil`.
    ///
    /// - Returns: A glass-card `MacHooViewNode` containing the assembled metric tile.
    public static func metricTile(
        id: String? = nil,
        title: String,
        value: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        accentHex: String? = nil
    ) -> MacHooViewNode {

        let valueNode = MacHooText(value, style: .title, weight: .semibold, lineLimit: 1)
        let card = MacHooGlassCard(cornerRadius: 14, padding: 10, accentHex: accentHex) {

            MacHooHStack(spacing: 6) {

                if let symbolName {

                    MacHooSymbol(symbolName, size: 13, weight: .semibold, colorHex: accentHex)

                }
                MacHooText(title, style: .caption, weight: .medium, lineLimit: 1)

            }

            // Key only the readout leaf rather than the outer glass card so 1 Hz telemetry patches
            // don't force the host to tear down and re-layout the entire backing card surface.
            if let id {

                valueNode.keyed(id)

            } else {

                valueNode

            }

            if let subtitle {

                MacHooText(subtitle, style: .caption, weight: .regular, lineLimit: 1)

            }

        }
        return card

    }

    /// Builds a single-line status row with a leading icon, stacked title/subtitle column, and optional trailing badge.
    ///
    /// - Parameters:
    ///   - title: Primary row title truncated to one line.
    ///   - subtitle: Optional secondary caption truncated to one line. Defaults to `nil`.
    ///   - symbolName: SF Symbol name rendered on the leading edge.
    ///   - badgeText: Optional status pill text anchored to the trailing edge. Defaults to `nil`.
    ///   - accentHex: Optional 6- or 8-digit hex tint applied to the symbol and badge. Defaults to `nil`.
    ///
    /// - Returns: A horizontal stack `MacHooViewNode` representing the status row.
    public static func statusRow(
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        badgeText: String? = nil,
        accentHex: String? = nil
    ) -> MacHooViewNode {

        MacHooHStack(spacing: 10, alignment: .center) {

            MacHooSymbol(symbolName, size: 16, weight: .semibold, colorHex: accentHex)

            MacHooVStack(spacing: 2, alignment: .leading) {

                MacHooText(title, style: .subheadline, weight: .semibold, lineLimit: 1)
                if let subtitle {

                    MacHooText(subtitle, style: .caption, weight: .regular, lineLimit: 1)

                }

            }

            MacHooSpacer()

            if let badgeText {

                MacHooBadge(badgeText, colorHex: accentHex)

            }

        }

    }

    /// Builds a camera-cutout-safe header flanking the hardware cutout with icon and badge while placing text below it.
    ///
    /// - Parameters:
    ///   - title: Centered header title placed below the camera cutout.
    ///   - subtitle: Optional secondary caption limited to two lines below `title`. Defaults to `nil`.
    ///   - symbolName: SF Symbol name anchored to the leading flank.
    ///   - badgeText: Optional pill text anchored to the trailing flank. Defaults to `nil`.
    ///   - accentHex: Optional 6- or 8-digit hex tint applied to the symbol and badge. Defaults to `nil`.
    ///
    /// - Returns: A `.cameraKeepoutRow` `MacHooViewNode`.
    public static func cameraSafeHeader(
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        badgeText: String? = nil,
        accentHex: String? = nil
    ) -> MacHooViewNode {

        // Icon and badge hug the flanks while text drops exclusively into centerBelowCamera so the
        // hardware camera pill never bisects the title on notched or Dynamic Island displays.
        MacHooCameraRow(
            leading: { MacHooSymbol(symbolName, size: 18, weight: .semibold, colorHex: accentHex) },
            centerBelowCamera: {

                MacHooVStack(spacing: 2, alignment: .center) {

                    MacHooText(title, style: .headline, weight: .semibold, lineLimit: 1)
                    if let subtitle {

                        MacHooText(subtitle, style: .caption, weight: .regular, lineLimit: 2)

                    }

                }

            },
            trailing: badgeText.map { text in { MacHooBadge(text, colorHex: accentHex) } }
        )

    }

    /// Builds a centered empty-state placeholder with an optional primary recovery button.
    ///
    /// The recovery button is included only when both `actionID` and `actionTitle` are non-`nil`.
    ///
    /// - Parameters:
    ///   - symbolName: SF Symbol name illustrating the empty state.
    ///   - title: Short single-line heading.
    ///   - message: Explanatory copy limited to three lines.
    ///   - actionID: Optional action identifier for the primary recovery button. Defaults to `nil`.
    ///   - actionTitle: Optional label for the primary recovery button. Defaults to `nil`.
    ///
    /// - Returns: A padded vertical stack `MacHooViewNode`.
    public static func emptyState(
        symbolName: String,
        title: String,
        message: String,
        actionID: String? = nil,
        actionTitle: String? = nil
    ) -> MacHooViewNode {

        MacHooVStack(spacing: 8, alignment: .center) {

            MacHooSymbol(symbolName, size: 24, weight: .medium)
            MacHooText(title, style: .headline, weight: .semibold, lineLimit: 1)
            MacHooText(message, style: .caption, weight: .regular, lineLimit: 3)
            if let actionID, let actionTitle {

                MacHooButton(id: actionID, title: actionTitle, role: .primary)

            }

        }
        .padded(12)

    }

    // MARK: - Action & Grid Layouts

    /// Builds a horizontal strip of action controls with uniform spacing.
    ///
    /// - Parameters:
    ///   - buttons: Ordered action nodes placed in the strip.
    ///   - spacing: Horizontal gap in points between adjacent items. Defaults to `8`.
    ///
    /// - Returns: A center-aligned `.hstack` `MacHooViewNode`.
    public static func actionBar(_ buttons: [MacHooViewNode], spacing: Double = 8) -> MacHooViewNode {

        .hstack(spacing: spacing, alignment: .center, children: buttons)

    }

    /// Builds a multi-column key/value readout grid from `(label, value)` pairs.
    ///
    /// - Parameters:
    ///   - pairs: Ordered label and value strings rendered with monospaced digits for values.
    ///   - columns: Requested column count, clamped to `1...MacHooUIValidationLimits.maxGridColumns`. Defaults to `2`.
    ///
    /// - Returns: A `.grid` `MacHooViewNode` containing one stacked tile per pair.
    public static func keyValueGrid(
        _ pairs: [(label: String, value: String)],
        columns: Int = 2
    ) -> MacHooViewNode {

        // Clamp defensively so dynamic callers passing 0 or 8 columns don't get blindsided by a
        // validateTree() failure over the wire.
        let clampedColumns = min(max(columns, 1), MacHooUIValidationLimits.maxGridColumns)
        let tiles = pairs.map { pair in

            MacHooVStack(spacing: 2, alignment: .leading) {

                MacHooText(pair.label, style: .caption, weight: .regular, lineLimit: 1)
                MacHooText(pair.value, style: .monospacedDigit, weight: .semibold, lineLimit: 1)

            }

        }
        return .grid(columns: clampedColumns, spacing: 8, children: tiles)

    }

    // MARK: - Credential & Token Cards

    /// Builds a labeled secret entry row whose submitted text stays masked and redacted from host logs.
    ///
    /// - Parameters:
    ///   - key: Form field key delivered in the submit callback.
    ///   - title: Caption displayed above the secure field.
    ///   - placeholder: Hint string shown while the input is empty.
    ///   - submitActionID: Action identifier emitted when the user commits the secret.
    ///
    /// - Returns: A vertical stack `MacHooViewNode` pairing the caption with a `MacHooSecureField`.
    public static func secretInputRow(
        key: String,
        title: String,
        placeholder: String,
        submitActionID: String
    ) -> MacHooViewNode {

        MacHooVStack(spacing: 4, alignment: .leading) {

            MacHooText(title, style: .caption, weight: .semibold, lineLimit: 1)
            MacHooSecureField(key: key, placeholder: placeholder, submitActionID: submitActionID)

        }

    }

    /// Builds a glass-framed copyable code card with optional masking for verification codes, tokens, or snippets.
    ///
    /// - Parameters:
    ///   - label: Short caption identifying the code.
    ///   - code: Copyable token or snippet string between `1` and `512` characters.
    ///   - masked: Pass `true` to mask the rendered characters while keeping one-click copy active. Defaults to `false`.
    ///
    /// - Returns: A glass card `MacHooViewNode` wrapping a `MacHooCopyableCode`.
    public static func codeCopyCard(
        label: String,
        code: String,
        masked: Bool = false
    ) -> MacHooViewNode {

        MacHooGlassCard(cornerRadius: 12, padding: 10) {

            MacHooCopyableCode(code, label: label, masked: masked)

        }

    }

}
