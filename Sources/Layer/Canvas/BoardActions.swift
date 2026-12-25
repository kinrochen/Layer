import AppKit
import SwiftUI

/// One native glass control above the hovered media, never baked into its
/// image. The canvas handles the actual press and drag to preserve selection.
struct AttachmentActions: View {
    var showPreview: Bool
    var body: some View {
        HStack(spacing: 0) {
            if showPreview {
                Image(systemName: "eye").frame(width: 32, height: 32)
                Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 14)
            }
            Image(systemName: "arrow.up.forward.square").frame(width: 32, height: 32)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(1)
        .foregroundStyle(Ink.primary)
        .frosted(17, tint: 0.60)
        .accessibilityHidden(true)
    }
}

final class BoardActionView: NSHostingView<AttachmentActions> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}
