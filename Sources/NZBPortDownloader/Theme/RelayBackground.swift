import AppKit
import SwiftUI

struct RelayBackground: View {
    let style: BackgroundStyle
    /// Passed in: a window background sits outside the view that sets the theme environment.
    let colorTheme: ColorTheme
    /// Only used by the transparent style.
    var transparency = AppearanceSettings.defaultTransparency
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// "Transparent" still lets the desktop through; "System" shows the theme almost fully.
    private var tint: Double {
        let base = colorTheme == .standard ? 0 : style == .translucent ? 0.55 : 0.85
        guard style == .translucent else { return base }
        // Towards 0 the window color covers the material, towards 1 it fades out.
        let offset = transparency * 2 - 1
        return offset < 0 ? base + (0.9 - base) * -offset : base * (1 - 0.7 * offset)
    }

    /// Above the middle the regular material fades out over a clearer one.
    private var materialOpacity: Double {
        style == .translucent ? min(1, 2 - transparency * 2) : 1
    }

    var body: some View {
        if reduceTransparency || style == .opaque {
            Color(nsColor: colorTheme.windowColor)
        } else {
            ZStack {
                if materialOpacity < 1 {
                    NativeMaterial(material: .hudWindow, state: .active)
                }
                NativeMaterial(material: RelayTheme.material(for: style), opacity: materialOpacity,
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
    var opacity = 1.0
    let state: NSVisualEffectView.State
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = state
        view.material = material
        view.alphaValue = opacity
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.state = state
        view.material = material
        view.alphaValue = opacity
    }
}
