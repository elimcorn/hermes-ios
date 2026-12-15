import SwiftUI

struct ConnectView: View {
    @EnvironmentObject private var store: AppStore
    var isFirstRun: Bool = false
    var onFinished: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false
    @State private var probeResult: String?

    var body: some View {
        VStack(spacing: 0) {
            if isFirstRun {
                DarkHeader(title: "连接 Hermes")
            } else {
                DarkHeader(title: "服务器", leadingTitle: "返回", onLeading: {
                    if let onFinished { onFinished() } else { dismiss() }
                })
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isFirstRun {
                        Text("输入 Hermes API 的地址和访问密钥，配置只保存在本机。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    DarkField(title: "API 地址",
                              placeholder: "https://api.example.com:8443",
                              text: $address,
                              keyboard: .URL)
                    DarkField(title: isFirstRun ? "访问密钥" : "访问密钥（留空沿用已保存的）",
                              placeholder: isFirstRun ? "Bearer 密钥" : "留空表示不修改",
                              text: $token,
                              secure: true)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: save) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在连接" : "保存")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("connect.save")
                    .disabled(busy)

                    HStack(spacing: 10) {
                        Button {
                            test()
                        } label: {
                            Text("测试连接")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)

                        if let probeResult {
                            Text(probeResult)
                                .font(.system(size: 12))
                                .foregroundStyle(probeResult.hasPrefix("连接正常") ? Theme.textSecondary : Theme.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }

                    Text("密钥仅存于系统钥匙串，不写入对话文件，也不会回显。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(16)
            }
        }
        .background(Theme.bg)
        .onAppear {
            if address.isEmpty { address = store.serverURL }
        }
    }

    private func test() {
        busy = true
        error = nil
        probeResult = nil
        Task { @MainActor in
            probeResult = await store.testConnection(urlString: address, token: token)
            busy = false
        }
    }

    private func save() {
        busy = true
        error = nil
        Task { @MainActor in
            let failure = await store.connect(urlString: address, token: token)
            busy = false
            if let failure {
                error = failure
                return
            }
            token = ""
            if let onFinished {
                onFinished()
            } else if !isFirstRun {
                dismiss()
            }
        }
    }
}
