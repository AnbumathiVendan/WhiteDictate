import AppKit
import SwiftUI

struct ThemePalette {
    let isDark: Bool

    var primaryText: Color {
        isDark ? Color.white.opacity(0.96) : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    var secondaryText: Color {
        isDark ? Color.white.opacity(0.54) : Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.55)
    }

    var waveformColor: Color {
        isDark ? Color.white.opacity(0.95) : Color(red: 0.13, green: 0.15, blue: 0.19).opacity(0.86)
    }

    var statusDotCore: Color {
        isDark ? Color.white : Color(red: 0.13, green: 0.15, blue: 0.19)
    }

    var statusDotHalo: Color {
        isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.13)
    }

    var divider: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    var cancelFill: Color {
        isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    var cancelHoverFill: Color {
        isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.12)
    }

    var cancelIcon: Color {
        isDark ? Color.white.opacity(0.85) : Color(white: 0.16).opacity(0.80)
    }

    var cardBackground: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    var cardHoverBackground: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.075)
    }

    var surfaceTint: Color {
        isDark ? Color(white: 0.06).opacity(0.34) : Color.white.opacity(0.22)
    }

    var glassTintNSColor: NSColor {
        isDark
            ? NSColor(white: 0.07, alpha: 0.36)
            : NSColor(white: 1.0, alpha: 0.24)
    }

    var borderGradient: LinearGradient {
        if isDark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.30),
                    Color.white.opacity(0.07),
                    Color.white.opacity(0.18),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.95),
                    Color.white.opacity(0.45),
                    Color.white.opacity(0.78),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var shadowColor: Color {
        isDark ? Color.black.opacity(0.42) : Color.black.opacity(0.15)
    }

    static func resolveIsDark(theme: AppTheme, systemColorScheme: ColorScheme) -> Bool {
        switch theme {
        case .system: return systemColorScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    static func resolveIsDarkAppKit(theme: AppTheme) -> Bool {
        switch theme {
        case .light: return false
        case .dark: return true
        case .system:
            let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }
    }
}

struct ModernGlassBackground: NSViewRepresentable {
    let isDark: Bool
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = NSView()
            applyAppearance(to: glass)
            return glass
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            applyAppearance(to: v)
            return v
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            applyAppearance(to: glass)
        } else if let v = nsView as? NSVisualEffectView {
            applyAppearance(to: v)
        }
    }

    @available(macOS 26.0, *)
    private func applyAppearance(to glass: NSGlassEffectView) {
        glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        glass.tintColor = ThemePalette(isDark: isDark).glassTintNSColor
    }

    private func applyAppearance(to v: NSVisualEffectView) {
        v.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

struct ThemeSegmentedPicker: View {
    @Binding var selection: AppTheme
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTheme.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: option.iconName)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(option.displayName)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? (palette.isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.75)) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.cardBackground)
        )
    }
}
