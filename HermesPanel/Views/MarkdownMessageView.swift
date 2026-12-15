import SwiftUI
import UIKit

struct MarkdownMessageView: View {
    let text: String
    let isStreaming: Bool
    var baseURL: String = ""
    var authToken: String? = nil

    @State private var blocks: [MarkdownBlock] = []
    @State private var lastParse = Date.distantPast
    @State private var pendingText = ""
    @State private var parseTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block.kind {
                case .prose:
                    ForEach(Array(block.text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        prose(line)
                    }
                case .code(let language):
                    MarkdownCodeBlock(text: block.text, language: language)
                case let .image(source, alt):
                    InlineImageCard(source: source, alt: alt, baseURL: baseURL, authToken: authToken)
                case let .video(source, title):
                    InlineVideoCard(source: source, title: title, baseURL: baseURL, authToken: authToken)
                case let .audio(source, title):
                    InlineAudioCard(source: source, title: title, baseURL: baseURL, authToken: authToken)
                case let .mediaPlaceholder(filename, reason):
                    MediaPlaceholderCard(filename: filename, reason: reason)
                }
            }
        }
        .font(.body)
        .foregroundStyle(Theme.textPrimary)
        .textSelection(.enabled)
        .onAppear { blocks = MarkdownBlocks.parse(text); lastParse = Date() }
        .onChange(of: text) { _, value in
            update(value, streaming: isStreaming)
        }
        .onChange(of: isStreaming) { _, streaming in
            if !streaming {
                parseTask?.cancel(); parseTask = nil
                blocks = MarkdownBlocks.parse(text); lastParse = Date()
            }
        }
        .onDisappear { parseTask?.cancel(); parseTask = nil }
    }

    @ViewBuilder private func prose(_ line: String) -> some View {
        let heading = line.prefix(while: { $0 == "#" }).count
        if heading > 0, heading <= 6, line.dropFirst(heading).hasPrefix(" ") {
            Text(inline(String(line.dropFirst(heading + 1))))
                .font(heading <= 2 ? .headline : .subheadline).bold()
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•"); Text(inline(String(line.dropFirst(2))))
            }
        } else if line.hasPrefix("> ") {
            Text(inline(String(line.dropFirst(2))))
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 2) }
        } else {
            Text(inline(line)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func update(_ value: String, streaming: Bool) {
        guard streaming else { blocks = MarkdownBlocks.parse(value); lastParse = Date(); return }
        pendingText = value
        guard parseTask == nil else { return }
        let delay = max(0.2 - Date().timeIntervalSince(lastParse), 0)
        parseTask = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            blocks = MarkdownBlocks.parse(pendingText)
            lastParse = Date()
            parseTask = nil
        }
    }
}

private struct MarkdownCodeBlock: View {
    let text: String
    let language: String
    @State private var expanded = false
    private var isLong: Bool { text.components(separatedBy: "\n").count > 500 }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.isEmpty ? "code" : language).font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { UIPasteboard.general.string = text } label: {
                    Label("复制", systemImage: "doc.on.doc").font(.caption)
                }.buttonStyle(.plain).accessibilityLabel("复制代码")
            }
            ScrollView(.horizontal) {
                Text(isLong && !expanded ? text.components(separatedBy: "\n").prefix(30).joined(separator: "\n") : text)
                    .font(.system(.body, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: true)
            }
            if isLong {
                Button(expanded ? "收起代码" : "展开代码（超过 500 行）") { expanded.toggle() }.font(.caption)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.codeBG))
    }
}
