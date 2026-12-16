import SwiftUI
import ChunUI

/// N-11: Side-by-side multi-model comparison sheet.
/// Sends the same prompt concurrently to two models and allows adopting either answer.
struct CompareView: View {
    @EnvironmentObject private var store: AppStore

    @State private var promptText: String = ""
    @State private var modelAID: String = ""
    @State private var modelBID: String = ""

    private var modelA: ModelEntry? { store.models.first(where: { $0.id == modelAID }) ?? store.models.first }
    private var modelB: ModelEntry? {
        store.models.first(where: { $0.id == modelBID })
            ?? store.models.dropFirst().first
            ?? store.models.first
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "双模型并排对比", trailingTitle: "完成", onTrailing: {
                store.cancelCompare()
                AppHelper.shared.dismissSheet()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if store.models.count < 2 {
                        Text("至少需要 2 个可用模型才能进行并排对比。")
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                    } else {
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                modelPickerPill(title: "模型 A", selection: $modelAID)
                                modelPickerPill(title: "模型 B", selection: $modelBID)
                            }
                            TextField("输入要对比的问题…", text: $promptText, axis: .vertical)
                                .lineLimit(2...5)
                                .font(.body)
                                .foregroundStyle(Color.cc.foreground)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

                            HStack(spacing: 10) {
                                CCNeoButton(store.isComparing ? "正在对比…" : "同时发送对比",
                                            variant: .primary,
                                            size: .medium,
                                            fullWidth: true) {
                                    guard let a = modelA, let b = modelB else { return }
                                    store.runSideBySideCompare(prompt: promptText, modelA: a, modelB: b)
                                }
                                .disabled(store.isComparing || promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if store.isComparing {
                                    CCNeoButton("停止", variant: .outline, size: .medium) {
                                        store.cancelCompare()
                                    }
                                }
                            }
                        }

                        if !store.compareResults.isEmpty {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(store.compareResults) { res in
                                    resultColumn(res)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .background(Color.cc.background)
        .onAppear {
            if modelAID.isEmpty { modelAID = store.models.first?.id ?? "" }
            if modelBID.isEmpty { modelBID = store.models.dropFirst().first?.id ?? store.models.first?.id ?? "" }
        }
    }

    private func modelPickerPill(title: String, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .ccText(font: .cc.smBold, color: .cc.mutedForeground)
            Picker(title, selection: selection) {
                ForEach(store.models) { entry in
                    Text(entry.displayName).tag(entry.id)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
        }
    }

    private func resultColumn(_ res: CompareModelResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(res.modelLabel)
                    .ccText(font: .cc.smBold, color: .cc.foreground)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if res.isStreaming {
                    ProgressView().controlSize(.mini)
                } else if let sec = res.elapsedSeconds {
                    Text(String(format: "%.1fs", sec))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.cc.mutedForeground)
                }
            }

            if let err = res.errorText {
                Text(err)
                    .ccText(font: .cc.sm, color: .cc.destructive)
            } else if res.text.isEmpty && res.isStreaming {
                Text("生成中…")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
            } else {
                Text(res.text)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.cc.foreground)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !res.isStreaming && !res.text.isEmpty {
                HStack(spacing: 6) {
                    if res.promptTokens + res.completionTokens > 0 {
                        Text("\(ContextLimits.abbreviated(res.promptTokens + res.completionTokens)) tok")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.cc.mutedForeground)
                    }
                    Spacer()
                    Button("采用为正式回复") {
                        store.adoptCompareResult(res, prompt: promptText)
                        AppHelper.shared.dismissSheet()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.cc.primary)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }
}
