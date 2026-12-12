import SwiftUI

/// 添加 / 编辑一个自定义端点。编辑时 Key 留空表示沿用原钥匙串里的值。
struct AddModelView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private let editing: ModelEntry?

    @State private var name: String
    @State private var modelID: String
    @State private var address: String
    @State private var key: String
    @State private var error: String?

    init(editing: ModelEntry? = nil) {
        self.editing = editing
        _name = State(initialValue: editing?.provider ?? "")
        _modelID = State(initialValue: editing?.model ?? "")
        _address = State(initialValue: editing?.baseURL ?? "")
        _key = State(initialValue: "")
        _error = State(initialValue: nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: editing == nil ? "添加模型" : "编辑模型",
                       leadingTitle: "取消",
                       onLeading: { dismiss() },
                       trailingTitle: "保存",
                       onTrailing: save)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DarkField(title: "显示名字",
                              placeholder: "例如 DeepSeek 官方",
                              text: $name)
                    DarkField(title: "模型 ID",
                              placeholder: "例如 deepseek-chat",
                              text: $modelID)
                    DarkField(title: "API 地址",
                              placeholder: "https://api.example.com/v1",
                              text: $address,
                              keyboard: .URL)
                    DarkField(title: editing == nil ? "Key" : "Key（留空不修改）",
                              placeholder: "接口密钥",
                              text: $key,
                              secure: true)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("模型 ID 是请求里真正发给接口的名字，单独填写后才能和显示名字区分开；留空则沿用名字。新模型直接请求该地址的 /chat/completions，Key 只保存在本机钥匙串。")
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
        let failure: String?
        if let editing {
            failure = store.updateCustomModel(editing,
                                              name: name,
                                              modelID: modelID,
                                              baseURL: address,
                                              key: key)
        } else {
            failure = store.addCustomModel(name: name,
                                           modelID: modelID,
                                           baseURL: address,
                                           key: key)
        }
        if let failure {
            error = failure
        } else {
            dismiss()
        }
    }
}
