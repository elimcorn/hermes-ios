import SwiftUI

struct AddModelView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var address = ""
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "添加模型",
                       leadingTitle: "取消",
                       onLeading: { dismiss() },
                       trailingTitle: "保存",
                       onTrailing: save)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DarkField(title: "名字（可选）",
                              placeholder: "例如 my-provider",
                              text: $name)
                    DarkField(title: "API 地址",
                              placeholder: "https://api.example.com/v1",
                              text: $address,
                              keyboard: .URL)
                    DarkField(title: "Key", placeholder: "接口密钥", text: $key, secure: true)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("名字同时作为调用时的模型 ID，留空则使用 default。新模型直接请求该地址的 /chat/completions，Key 只保存在本机钥匙串。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .background(Theme.bg)
    }

    private func save() {
        let failure = store.addCustomModel(name: name, baseURL: address, key: key)
        if let failure {
            error = failure
        } else {
            dismiss()
        }
    }
}
