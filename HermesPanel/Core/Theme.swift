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

    /// E-04: Semantic layout & typography tokens.
    enum Radius {
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 18
        static let pill: CGFloat = 999
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
    }

    static func tagColor(hex: String?) -> Color {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return brandAccent
        }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return brandAccent }
        return Color(hex: value)
    }
}

private struct CatEarTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Hermes cute orange-cat avatar matching the 1.26/1.27 App Icon (N-10).
/// Animates lightly with `TimelineView` only while `isStreaming` is true and the view is active/visible;
/// completely static when idle, off-screen, or backgrounded (zero `repeatForever`).
struct AvatarView: View {
    var size: CGFloat = 34
    var isStreaming: Bool = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false

    private var shouldAnimate: Bool {
        isStreaming && isVisible && scenePhase == .active
    }

    private static let badgeBG = Color.adaptive(light: 0xFFF4E2, dark: 0x202634)
    private static let furMain = Color(hex: 0xF69E48)
    private static let furStripe = Color(hex: 0xCE6822)
    private static let earInner = Color(hex: 0xFCB8AE)
    private static let muzzle = Color(hex: 0xFFF4E4)
    private static let eyeDark = Color(hex: 0x2A1E1A)
    private static let nosePink = Color(hex: 0xEE7876)
    private static let cheekPink = Color(hex: 0xFF9288)

    var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    catBadge(time: timeline.date.timeIntervalSinceReferenceDate, active: true)
                }
            } else {
                catBadge(time: 0, active: false)
            }
        }
        .frame(width: size, height: size)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .accessibilityIdentifier("chat.avatar")
        .accessibilityLabel(isStreaming ? "Hermes 正在回复" : "Hermes 橘猫头像")
    }

    private func catBadge(time: TimeInterval, active: Bool) -> some View {
        // Gentle 1.5s happy bob & subtle occasional blink while streaming; static when idle.
        let pulse = active ? (0.5 + 0.5 * sin(time * (.pi * 2.0 / 1.5))) : 0.0
        let bobY: CGFloat = active ? CGFloat(-sin(time * (.pi * 2.0 / 1.5))) * (size * 0.032) : 0
        let tiltDeg: Double = active ? sin(time * (.pi * 2.0 / 2.2)) * 3.5 : 0
        let blinkCycle = active ? time.truncatingRemainder(dividingBy: 3.2) : 0.0
        let eyeScaleY: CGFloat = (active && blinkCycle > 3.04) ? 0.22 : 1.0

        return ZStack {
            Circle()
                .fill(Self.badgeBG)

            ZStack {
                // Ears
                HStack(spacing: size * 0.16) {
                    ZStack {
                        CatEarTriangle()
                            .fill(Self.furMain)
                            .frame(width: size * 0.24, height: size * 0.24)
                        CatEarTriangle()
                            .fill(Self.earInner)
                            .frame(width: size * 0.13, height: size * 0.13)
                            .offset(y: size * 0.025)
                    }
                    .rotationEffect(.degrees(-14))

                    ZStack {
                        CatEarTriangle()
                            .fill(Self.furMain)
                            .frame(width: size * 0.24, height: size * 0.24)
                        CatEarTriangle()
                            .fill(Self.earInner)
                            .frame(width: size * 0.13, height: size * 0.13)
                            .offset(y: size * 0.025)
                    }
                    .rotationEffect(.degrees(14))
                }
                .offset(y: -size * 0.18)

                // Round orange cat head
                Ellipse()
                    .fill(Self.furMain)
                    .frame(width: size * 0.68, height: size * 0.58)
                    .offset(y: size * 0.05)

                // Forehead tabby stripes
                HStack(spacing: size * 0.04) {
                    Capsule().fill(Self.furStripe).frame(width: max(1.3, size * 0.042), height: size * 0.11)
                    Capsule().fill(Self.furStripe).frame(width: max(1.5, size * 0.048), height: size * 0.14)
                    Capsule().fill(Self.furStripe).frame(width: max(1.3, size * 0.042), height: size * 0.11)
                }
                .offset(y: -size * 0.16)

                // Cream muzzle
                Ellipse()
                    .fill(Self.muzzle)
                    .frame(width: size * 0.36, height: size * 0.25)
                    .offset(y: size * 0.17)

                // Rosy cheeks
                HStack(spacing: size * 0.30) {
                    Ellipse().fill(Self.cheekPink.opacity(0.55)).frame(width: size * 0.11, height: size * 0.065)
                    Ellipse().fill(Self.cheekPink.opacity(0.55)).frame(width: size * 0.11, height: size * 0.065)
                }
                .offset(y: size * 0.14)

                // Big glossy eyes
                HStack(spacing: size * 0.14) {
                    catEye(eyeScaleY: eyeScaleY)
                    catEye(eyeScaleY: eyeScaleY)
                }
                .offset(y: size * 0.04)

                // Tiny pink nose
                Ellipse()
                    .fill(Self.nosePink)
                    .frame(width: size * 0.08, height: size * 0.055)
                    .offset(y: size * 0.13)
            }
            .offset(y: bobY)
            .rotationEffect(.degrees(tiltDeg))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(
                    active ? Color.cc.primary.opacity(0.55 + 0.35 * pulse) : Color.cc.border,
                    lineWidth: active ? 1.8 : 1
                )
        )
        .shadow(color: (active ? Color.cc.primary : Self.furMain).opacity(active ? (0.28 + 0.18 * pulse) : 0.16), radius: 5, y: 2)
    }

    private func catEye(eyeScaleY: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(Self.eyeDark)
                .frame(width: size * 0.13, height: size * 0.13)
            Circle()
                .fill(Color.white)
                .frame(width: size * 0.048, height: size * 0.048)
                .offset(x: size * 0.02, y: size * 0.018)
        }
        .scaleEffect(y: eyeScaleY)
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
