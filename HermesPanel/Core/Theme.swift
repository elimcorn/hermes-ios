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

/// Hermes little-robot avatar matching the 1.25 App Icon.
/// Animates lightly with `TimelineView` only while `isStreaming` is true and the view is active/visible;
/// completely static when idle, off-screen, or backgrounded.
struct AvatarView: View {
    var size: CGFloat = 34
    var isStreaming: Bool = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false

    private var shouldAnimate: Bool {
        isStreaming && isVisible && scenePhase == .active
    }

    var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    robotBadge(time: timeline.date.timeIntervalSinceReferenceDate, active: true)
                }
            } else {
                robotBadge(time: 0, active: false)
            }
        }
        .frame(width: size, height: size)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .accessibilityIdentifier("chat.avatar")
        .accessibilityLabel(isStreaming ? "Hermes 正在回复" : "Hermes 头像")
    }

    private func robotBadge(time: TimeInterval, active: Bool) -> some View {
        // Gentle 1.6s breathing cycle for antenna orb & eye luminance, plus an occasional soft blink.
        let pulse = active ? (0.5 + 0.5 * sin(time * (.pi * 2.0 / 1.6))) : 0.0
        let blinkCycle = active ? time.truncatingRemainder(dividingBy: 3.4) : 0.0
        let eyeScaleY: CGFloat = (active && blinkCycle > 3.22) ? 0.25 : 1.0
        let orbScale: CGFloat = active ? (0.94 + 0.16 * pulse) : 1.0
        let haloOpacity: Double = active ? (0.28 + 0.42 * pulse) : 0.0
        let eyeOpacity: Double = active ? (0.82 + 0.18 * pulse) : 1.0

        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.cc.primary.opacity(0.86), Color.cc.primary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Vector little robot matching AppIcon proportions
            ZStack {
                // Antenna pulse halo when streaming
                Circle()
                    .fill(Color(hex: 0x78ECFF).opacity(haloOpacity))
                    .frame(width: size * 0.30, height: size * 0.30)
                    .offset(y: -size * 0.30)
                    .scaleEffect(orbScale)

                // Antenna stem
                Capsule()
                    .fill(Color.white.opacity(0.94))
                    .frame(width: max(1.4, size * 0.055), height: size * 0.15)
                    .offset(y: -size * 0.21)

                // Antenna orb
                Circle()
                    .fill(active ? Color(hex: 0x8CF2FF) : Color(hex: 0xB8F5FF))
                    .overlay(Circle().stroke(Color.white, lineWidth: max(0.8, size * 0.025)))
                    .frame(width: size * 0.135, height: size * 0.135)
                    .scaleEffect(orbScale)
                    .offset(y: -size * 0.30)

                // Ear pods
                HStack(spacing: size * 0.50) {
                    RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
                        .fill(Color.white.opacity(0.84))
                        .frame(width: size * 0.095, height: size * 0.20)
                    RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
                        .fill(Color.white.opacity(0.84))
                        .frame(width: size * 0.095, height: size * 0.20)
                }
                .offset(y: size * 0.06)

                // Head shell
                RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                    .fill(Color.white)
                    .frame(width: size * 0.58, height: size * 0.46)
                    .offset(y: size * 0.06)

                // Dark visor
                RoundedRectangle(cornerRadius: size * 0.11, style: .continuous)
                    .fill(Color(hex: 0x12223E))
                    .frame(width: size * 0.44, height: size * 0.28)
                    .offset(y: size * 0.06)

                // Eyes + smile inside visor
                VStack(spacing: size * 0.035) {
                    HStack(spacing: size * 0.085) {
                        Capsule()
                            .fill(Color(hex: 0x54E0FF).opacity(eyeOpacity))
                            .frame(width: size * 0.085, height: size * 0.105)
                            .scaleEffect(y: eyeScaleY)
                        Capsule()
                            .fill(Color(hex: 0x54E0FF).opacity(eyeOpacity))
                            .frame(width: size * 0.085, height: size * 0.105)
                            .scaleEffect(y: eyeScaleY)
                    }
                    Capsule()
                        .fill(Color(hex: 0x76E4FF).opacity(0.92))
                        .frame(width: size * 0.11, height: max(1.2, size * 0.032))
                }
                .offset(y: size * 0.065)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            Circle()
                .stroke(
                    active ? Color(hex: 0x8CF2FF).opacity(0.45 + 0.35 * pulse) : Color.white.opacity(0.22),
                    lineWidth: active ? 1.5 : 1
                )
        )
        .shadow(color: Color.cc.primary.opacity(active ? (0.28 + 0.18 * pulse) : 0.22), radius: 6, y: 2)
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
