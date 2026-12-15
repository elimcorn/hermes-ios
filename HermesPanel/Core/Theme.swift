import SwiftUI
import UIKit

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

/// Telegram-flavoured palette that adapts to the system light/dark appearance.
enum Theme {
    static let bg = Color.adaptive(light: 0xF1F4F8, dark: 0x0E1621)
    static let chatBG = Color.adaptive(light: 0xFFFFFF, dark: 0x17212B)
    static let sidebarBG = Color.adaptive(light: 0xE9EEF4, dark: 0x0E1621)
    static let barBG = Color.adaptive(light: 0xFCFDFE, dark: 0x17212B)
    static let cellBG = Color.adaptive(light: 0xFFFFFF, dark: 0x1A2430)
    static let cellSelected = Color.adaptive(light: 0xD9E8FA, dark: 0x22303F)
    static let card = Color.adaptive(light: 0xFFFFFF, dark: 0x1C2733)
    static let cardMuted = Color.adaptive(light: 0xEDF1F6, dark: 0x18222E)
    static let inputBG = Color.adaptive(light: 0xEFF3F8, dark: 0x1F2C38)
    static let accent = Color.adaptive(light: 0x2C8BE8, dark: 0x3FA5F5)
    static let danger = Color.adaptive(light: 0xE0484D, dark: 0xFF5A5A)
    static let online = Color.adaptive(light: 0x22A06B, dark: 0x3BD18A)
    static let warning = Color.adaptive(light: 0xD97706, dark: 0xF59E0B)
    static let bubbleOut = Color.adaptive(light: 0xD8E9FB, dark: 0x2B5278)
    static let bubbleIn = Color.adaptive(light: 0xF2F5F9, dark: 0x182533)
    static let textPrimary = Color.adaptive(light: 0x16202B, dark: 0xE9EEF3)
    static let textSecondary = Color.adaptive(light: 0x6B7B8C, dark: 0x7D8E9E)
    static let hairline = Color.adaptive(light: 0xDBE2EB, dark: 0x0B121A)
    static let stroke = Color.adaptive(light: 0x0F2233, dark: 0xFFFFFF)
    /// The gear above the plus button: a deep grey circle in both schemes.
    static let gearBG = Color.adaptive(light: 0x5A6774, dark: 0x2B3745)

    /// Frosted-glass picker: the old white tints washed out in light mode and
    /// turned the whole panel milky in dark mode. Resolve per scheme instead.
    static let glassTint = Color.adaptive(light: 0xFFFFFF, dark: 0x0C141D)
    static let glassStroke = Color.adaptive(light: 0x0F2233, dark: 0xFFFFFF)
    static let glassDivider = Color.adaptive(light: 0x0F2233, dark: 0xFFFFFF)
    static let glassField = Color.adaptive(light: 0x0F2233, dark: 0xFFFFFF)

    static let codeBG = Color.adaptive(light: 0xE4EAF0, dark: 0x101923)
    static let textTertiary = Color.adaptive(light: 0x596A7C, dark: 0xA1AFBD)
    static let drawerWidth: CGFloat = 304

    static var bubbleStroke: Color { stroke.opacity(0.07) }
}

struct AvatarView: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0x5FC0FF), Color(hex: 0x2A6FDB)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text("H")
                .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: Color(hex: 0x2A6FDB).opacity(0.25), radius: 6, y: 2)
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
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
    }
}

/// Day separator inside the transcript.
struct DatePill: View {
    let date: Date

    var body: some View {
        Text(Self.format(date))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Theme.cardMuted))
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
