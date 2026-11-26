import SwiftUI

struct PortScopeTheme {
    let colorScheme: ColorScheme

    var isLight: Bool { colorScheme == .light }

    // Follows default light design system: #f7f8fa / #ffffff / #1a1d23 / #2563eb
    var pageBackground: Color {
        isLight ? Color(hex: 0xF7F8FA) : Color(hex: 0x16181D)
    }

    var cardBackground: Color {
        isLight ? Color(hex: 0xFFFFFF) : Color(hex: 0x1F232B)
    }

    var elevatedBackground: Color {
        isLight ? Color(hex: 0xF1F3F7) : Color(hex: 0x282D37)
    }

    var primaryText: Color {
        isLight ? Color(hex: 0x1A1D23) : Color(hex: 0xF3F4F6)
    }

    var secondaryText: Color {
        isLight ? Color(hex: 0x5B6472) : Color(hex: 0x9CA3AF)
    }

    var mutedText: Color {
        isLight ? Color(hex: 0x8791A0) : Color(hex: 0x6B7280)
    }

    var border: Color {
        isLight ? Color(hex: 0xE5E8EE) : Color(hex: 0x313744)
    }

    var accent: Color {
        isLight ? Color(hex: 0x2563EB) : Color(hex: 0x60A5FA)
    }

    var accentSoft: Color {
        isLight ? Color(hex: 0xEFF4FF) : Color(hex: 0x1E3A5F).opacity(0.45)
    }

    var danger: Color {
        isLight ? Color(hex: 0xDC2626) : Color(hex: 0xF87171)
    }

    var dangerSoft: Color {
        isLight ? Color(hex: 0xFEF2F2) : Color(hex: 0x451A1A).opacity(0.6)
    }

    var dangerBorder: Color {
        isLight ? Color(hex: 0xFCA5A5) : Color(hex: 0x991B1B)
    }

    var warning: Color {
        isLight ? Color(hex: 0xB45309) : Color(hex: 0xFBBF24)
    }

    var warningSoft: Color {
        isLight ? Color(hex: 0xFFFBEB) : Color(hex: 0x452A0B).opacity(0.6)
    }

    var success: Color {
        isLight ? Color(hex: 0x15803D) : Color(hex: 0x4ADE80)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
