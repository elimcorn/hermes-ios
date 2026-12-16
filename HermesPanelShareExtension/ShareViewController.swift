import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// C-12: Share Extension accepting text, URLs, and images from Safari/Photos/Files
/// and forwarding them to HermesPanel via AppGroupStore + `hermespanel://share`.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareSheetRootView(
            extensionContext: extensionContext,
            onDismiss: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            },
            onOpenHost: { [weak self] url in
                self?.openContainerApp(url: url)
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        ))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func openContainerApp(url: URL) {
        extensionContext?.open(url, completionHandler: nil)
    }
}

private struct ShareSheetRootView: View {
    let extensionContext: NSExtensionContext?
    let onDismiss: () -> Void
    let onOpenHost: (URL) -> Void

    @State private var sharedText = ""
    @State private var sharedURL = ""
    @State private var sharedImageData: Data?
    @State private var selectedConversationID: String?
    @State private var conversations: [AppGroupStore.ConversationSummary] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("目标对话") {
                    Picker("发送到", selection: $selectedConversationID) {
                        Text("当前活动对话").tag(String?.none)
                        ForEach(conversations) { conv in
                            Text(conv.title).tag(Optional(conv.id))
                        }
                    }
                }
                Section("分享内容") {
                    if !sharedURL.isEmpty {
                        Text(sharedURL)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    TextEditor(text: $sharedText)
                        .frame(minHeight: 88)
                    if sharedImageData != nil {
                        Label("已附带 1 张图片", systemImage: "photo")
                            .font(.footnote)
                            .foregroundStyle(.blue)
                    }
                }
            }
            .navigationTitle("发送到 Hermes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onDismiss)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送") {
                        let payload = AppGroupStore.PendingSharePayload(
                            text: sharedText.isEmpty ? nil : sharedText,
                            urlString: sharedURL.isEmpty ? nil : sharedURL,
                            imageBase64: sharedImageData?.base64EncodedString(),
                            imageName: sharedImageData != nil ? "shared.jpg" : nil,
                            targetConversationID: selectedConversationID
                        )
                        AppGroupStore.savePendingShare(payload)
                        if let url = URL(string: "hermespanel://share") {
                            onOpenHost(url)
                        } else {
                            onDismiss()
                        }
                    }
                    .disabled(sharedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sharedURL.isEmpty && sharedImageData == nil)
                }
            }
        }
        .task {
            conversations = AppGroupStore.loadSnapshot().recentConversations
            await loadSharedItems()
        }
    }

    private func loadSharedItems() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return }
        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    sharedURL = url.absoluteString
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    sharedText = text
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let img = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) as? UIImage {
                        sharedImageData = img.jpegData(compressionQuality: 0.8)
                    } else if let fileURL = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) as? URL,
                              let data = try? Data(contentsOf: fileURL),
                              let img = UIImage(data: data) {
                        sharedImageData = img.jpegData(compressionQuality: 0.8)
                    }
                }
            }
        }
    }
}
