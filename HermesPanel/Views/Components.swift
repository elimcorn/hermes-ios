import SwiftUI
import UIKit
import ChunUI

struct DarkField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .ccText(font: .cc.smBold, color: .cc.mutedForeground)

            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .font(.cc.base)
            .foregroundStyle(Color.cc.foreground)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.cc.border, lineWidth: 1)
            )
            .tint(Color.cc.primary)
        }
    }
}

struct DarkHeader: View {
    let title: String
    var leadingTitle: String?
    var onLeading: (() -> Void)?
    var trailingTitle: String?
    var onTrailing: (() -> Void)?

    var body: some View {
        ZStack {
            Text(title)
                .ccText(font: .cc.baseBold, color: .cc.foreground)

            HStack {
                if let leadingTitle, let onLeading {
                    Button(action: onLeading) {
                        Text(leadingTitle)
                            .ccText(font: .cc.base, color: .cc.primary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if let trailingTitle, let onTrailing {
                    Button(action: onTrailing) {
                        Text(trailingTitle)
                            .ccText(font: .cc.baseBold, color: .cc.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color.cc.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.cc.border).frame(height: 1)
        }
    }
}

enum Keyboard {
    @MainActor
    static func dismiss() {
        AppHelper.shared.dismissKeyboard()
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.cc.baseBold)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .foregroundStyle(Color.cc.primaryForeground)
            .ccNeoChrome(.primary, height: 46)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
