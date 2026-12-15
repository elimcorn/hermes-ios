import SwiftUI
import UIKit
import ChunUI

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// Follows the system appearance instead of a fixed scheme.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

/// Semantic palette shim backed by ChunUI (`Color.cc.*`) with Hermes Panel's single brand accent.
enum Theme {
    /// Hermes Panel's single brand accent passed into `CCColors.primary`.
    static let brandAccent = Color.adaptive(light: 0x2C8BE8, dark: 0x3FA5F5)

    static var bg: Color { Color.cc.background }
    static var chatBG: Color { Color.cc.background }
    static var sidebarBG: Color { Color.cc.sidebarBg }
    static var barBG: Color { Color.cc.panel }
    static var cellBG: Color { Color.cc.card }
    static var cellSelected: Color { Color.cc.primary.opacity(0.14) }
    static var card: Color { Color.cc.card }
    static var cardMuted: Color { Color.cc.muted }
    static var inputBG: Color { Color.cc.input }
    static var accent: Color { Color.cc.primary }
    static var danger: Color { Color.cc.destructive }
    static var online: Color { Color.cc.success }
    static var warning: Color { Color.cc.warning }
    static var bubbleOut: Color { Color.cc.primary.opacity(0.16) }
    static var bubbleIn: Color { Color.cc.card }
    static var textPrimary: Color { Color.cc.foreground }
    static var textSecondary: Color { Color.cc.mutedForeground }
    static var hairline: Color { Color.cc.border }
    static var stroke: Color { Color.cc.foreground }
    static var gearBG: Color { Color.cc.sidebarAccent }

    /// Frosted-glass picker tokens backed by ChunUI semantic colors.
    static var glassTint: Color { Color.cc.card }
    static var glassStroke: Color { Color.cc.border }
    static var glassDivider: Color { Color.cc.border }
    static var glassField: Color { Color.cc.muted }

    static var codeBG: Color { Color.cc.muted }
    static var textTertiary: Color { Color.cc.mutedForeground.opacity(0.85) }
    static let drawerWidth: CGFloat = 304

    static var bubbleStroke: Color { Color.cc.border.opacity(0.75) }
}

struct AvatarView: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.cc.primary.opacity(0.82), Color.cc.primary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text("H")
                .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: Color.cc.primary.opacity(0.24), radius: 6, y: 2)
        .accessibilityLabel("Hermes 头像")
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .ccText(font: .cc.smBold, color: .cc.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
    }
}

/// Day separator inside the transcript.
struct DatePill: View {
    let date: Date

    var body: some View {
        Text(Self.format(date))
            .ccText(font: .cc.sm, color: .cc.mutedForeground)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.cc.muted))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
    }

    static func format(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        time.locale = Locale(identifier: "zh_CN")

        if calendar.isDateInToday(date) { return "今天 " + time.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天 " + time.string(from: date) }

        let day = DateFormatter()
        day.dateFormat = "M月d日"
        day.locale = Locale(identifier: "zh_CN")
        return day.string(from: date) + " " + time.string(from: date)
    }
}
