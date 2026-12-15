import SwiftUI
import ChunUI

/// 添加 / 编辑一个自定义端点。编辑时 Key 留空表示沿用原钥匙串里的值。
struct AddModelView: View {
    @EnvironmentObject private var store: AppStore

    private let editing: ModelEntry?

    @State private var name: String
    @State private var modelID: String
    @State private var address: String
    @State private var key: String
    @State private var error: String?

    private struct Draft: Equatable {
        let name: String
        let modelID: String
        let address: String
        let key: String
    }

    private let baseline: Draft

    init(editing: ModelEntry? = nil) {
        self.editing = editing
        let initialName = editing?.provider ?? ""
        let initialModelID = editing?.model ?? ""
        let initialAddress = editing?.baseURL ?? ""
        _name = State(initialValue: initialName)
        _modelID = State(initialValue: initialModelID)
        _address = State(initialValue: initialAddress)
        _key = State(initialValue: "")
        _error = State(initialValue: nil)
        self.baseline = Draft(name: initialName, modelID: initialModelID, address: initialAddress, key: "")
    }

    private var currentDraft: Draft {
        Draft(name: name, modelID: modelID, address: address, key: key)
    }

    var body: some View {
        VStack(spacing: 0) {
            CCEditSheetHeader(title: editing == nil ? "添加模型" : "编辑模型")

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
                            .ccText(font: .cc.sm, color: .cc.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("模型 ID 是请求里真正发给接口的名字，单独填写后才能和显示名字区分开；留空则沿用名字。新模型直接请求该地址的 /chat/completions，Key 只保存在本机钥匙串。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .background(Color.cc.background)
        .ccEditSheetDirty(currentDraft, baseline: baseline)
        .ccEditSheetSave {
            await performSave()
        }
    }

    private func performSave() async -> Bool {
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
            return false
        }
        return true
    }
}
