import AppKit
import SwiftUI

struct RelayBackground: View {
    let style: BackgroundStyle
    /// Passed in: a window background sits outside the view that sets the theme environment.
    let colorTheme: ColorTheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// "Transparent" still lets the desktop through; "System" shows the theme almost fully.
    private var tint: Double {
        guard colorTheme != .standard else { return 0 }
        return style == .translucent ? 0.55 : 0.85
    }

    var body: some View {
        if reduceTransparency || style == .opaque {
            Color(nsColor: colorTheme.windowColor)
        } else {
            ZStack {
                NativeMaterial(material: RelayTheme.material(for: style),
                               state: style == .translucent ? .active : .followsWindowActiveState)
                Color(nsColor: colorTheme.windowColor).opacity(tint)
            }
        }
    }
}

/// Native box for the standard theme, filled with the theme color otherwise.
struct RelayGroupBoxStyle: GroupBoxStyle {
    let theme: ColorTheme

    func makeBody(configuration: Configuration) -> some View {
        if theme == .standard {
            GroupBox(configuration)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                configuration.label.font(.subheadline).padding(.leading, 10)
                configuration.content
                    .padding(8)
                    .background(theme.boxColor, in: RoundedRectangle(cornerRadius: RelayTheme.rowRadius, style: .continuous))
            }
        }
    }
}

extension View {
    /// Dialogs follow the color theme too; the standard theme keeps the native sheet.
    @ViewBuilder
    func relayDialogBackground(_ theme: ColorTheme) -> some View {
        if theme == .standard { self } else { presentationBackground(Color(nsColor: theme.windowColor)) }
    }
}

private struct NativeMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let state: NSVisualEffectView.State
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = state
        view.material = material
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.state = state
        view.material = material
    }
}
