import DownloaderCore
import SwiftUI

/// Adjusts the transparent window background. The window behind this page is the live preview.
struct TransparencySettingsView: View {
    let appearance: AppearanceSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Like the macOS slider: clear on the left, tinted on the right.
    private var position: Binding<Double> {
        Binding(get: { 1 - appearance.transparency }, set: { appearance.transparency = 1 - $0 })
    }

    private var available: Bool { appearance.background == .translucent && !reduceTransparency }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                // Outside the slider: its own end labels take the tint and get hard to read.
                Text(L("Durchsichtig")).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: position, in: 0...1) { Text(L("Transparenz")) }
                    .accessibilityValue(Text(appearance.transparency, format: .percent.precision(.fractionLength(0))))
                .labelsHidden()
                .appTooltip(L("Stellt ein, wie stark der Schreibtisch durchscheint."))
                Text(L("Getönt")).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(appearance.transparency, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            .disabled(!available)
            if reduceTransparency {
                hint(L("In den macOS-Bedienungshilfen ist „Transparenz reduzieren“ eingeschaltet."))
            } else if appearance.background != .translucent {
                hint(L("Gilt nur, wenn der Fensterhintergrund auf „Transparent“ steht."))
            }
            Button(L("Standard wiederherstellen")) { appearance.transparency = AppearanceSettings.defaultTransparency }
                .disabled(!available || appearance.transparency == AppearanceSettings.defaultTransparency)
                .appTooltip(L("Setzt die Transparenz auf 50 %."))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}
