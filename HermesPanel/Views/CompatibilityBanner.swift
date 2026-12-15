import SwiftUI

struct CompatibilityBanner: View {
    let capabilities: GatewayCapabilities
    let feature: String
    let title: String
    @State private var dismissed = false
    var body: some View {
        if !dismissed, capabilities.probeError != nil || capabilities.missingFields.contains(feature) {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(capabilities.probeError ?? "网关版本较旧，\(title)不可用，请升级网关")
                Spacer(minLength: 0)
                Button { dismissed = true } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭兼容提示")
            }
            .font(.caption)
            .foregroundStyle(Theme.warning)
            .padding(12)
            .background(Theme.warning.opacity(0.12))
            .accessibilityIdentifier("compatibility.\(feature)")
        }
    }
}
