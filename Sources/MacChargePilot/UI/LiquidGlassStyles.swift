import SwiftUI

/// Shared visual tokens and Liquid Glass (`macOS 26+`) / Sequoia (`macOS 15`) adaptive helpers.
enum MacSignatureStyle {
    static let accent = Color.cyan
}

extension View {
    @ViewBuilder
    func adaptiveCardSurface(
        tint: Color = .secondary,
        fillOpacity: Double = 0.10,
        strokeOpacity: Double = 0.16,
        cornerRadius: CGFloat = 12
    ) -> some View {
        if #available(macOS 26.0, *) {
            self
                .background(
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(cornerRadius)), isUniform: true)
                        .fill(tint.opacity(fillOpacity))
                )
                .overlay(
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(cornerRadius)), isUniform: true)
                        .stroke(tint.opacity(strokeOpacity), lineWidth: 0.5)
                )
        } else {
            self
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint.opacity(fillOpacity))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(tint.opacity(strokeOpacity), lineWidth: 0.5)
                )
        }
    }

    @ViewBuilder
    func adaptiveHUDSurface(tint: Color = MacSignatureStyle.accent) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
                )
        } else {
            self
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
                )
        }
    }

    @ViewBuilder
    func adaptivePrimaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    func adaptiveSecondaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }
}
