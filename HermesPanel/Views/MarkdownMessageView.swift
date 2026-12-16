import SwiftUI
import UIKit

struct MarkdownMessageView: View {
    let text: String
    let isStreaming: Bool
    var baseURL: String = ""
    var authToken: String? = nil
    var fontScale: ChatFontScale = .standard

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
                    MarkdownCodeBlock(text: block.text, language: language, fontScale: fontScale)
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
        .font(.system(size: fontScale.bodySize))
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
                .font(.system(size: heading <= 2 ? fontScale.bodySize + 2 : fontScale.bodySize + 0.5, weight: .bold))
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

/// C-16: Zero-dependency lightweight syntax highlighter for Swift, Python, JSON, Shell, and JS/TS.
enum CodeHighlighter {
    private static let keywordColor = Color.adaptive(light: 0x9B2393, dark: 0xFC5FA3)
    private static let stringColor = Color.adaptive(light: 0xC41A16, dark: 0xFC6A5D)
    private static let commentColor = Color.adaptive(light: 0x5D6C79, dark: 0x6C7986)
    private static let numberColor = Color.adaptive(light: 0x1C00CF, dark: 0xD0BF69)

    private static let swiftKeywords = "func|let|var|struct|class|enum|protocol|extension|import|return|if|else|guard|switch|case|default|for|while|in|async|await|throws|try|catch|private|public|internal|static|self|Self|nil|true|false|some|any|where|init|defer|do"
    private static let pythonKeywords = "def|class|import|from|as|return|if|elif|else|for|while|in|try|except|finally|with|lambda|yield|pass|break|continue|True|False|None|and|or|not|is|async|await|raise|global|nonlocal"
    private static let shellKeywords = "if|then|else|elif|fi|for|do|done|while|case|esac|function|return|export|local|echo|exit|cd|ls|grep|awk|sed|curl|sudo|set|unset"
    private static let jsKeywords = "function|const|let|var|return|if|else|switch|case|for|while|of|in|class|extends|import|export|default|from|async|await|try|catch|finally|new|this|null|undefined|true|false|type|interface"

    static func highlight(_ code: String, language: String) -> AttributedString {
        var result = AttributedString(code)
        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ns = code as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        guard fullRange.length > 0, fullRange.length <= 24_000 else { return result }

        func apply(pattern: String, color: Color, options: NSRegularExpression.Options = []) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for match in regex.matches(in: code, range: fullRange) {
                guard let swiftRange = Range(match.range, in: code),
                      let attrRange = Range(swiftRange, in: result) else { continue }
                result[attrRange].foregroundColor = color
            }
        }

        // Numbers
        apply(pattern: #"\b\d+(?:\.\d+)?\b"#, color: numberColor)

        // Language keywords
        let keywords: String?
        switch lang {
        case "swift":
            keywords = swiftKeywords
        case "python", "py":
            keywords = pythonKeywords
        case "sh", "bash", "zsh", "shell":
            keywords = shellKeywords
        case "js", "javascript", "ts", "typescript":
            keywords = jsKeywords
        case "json":
            keywords = "true|false|null"
        default:
            keywords = nil
        }
        if let keywords {
            apply(pattern: "\\b(?:\(keywords))\\b", color: keywordColor)
        }

        // Strings (double & single quoted)
        apply(pattern: #""(?:\\.|[^"\\])*""#, color: stringColor)
        if lang != "json" {
            apply(pattern: #"'(?:\\.|[^'\\])*'"#, color: stringColor)
        }

        // Comments (applied last so comment color wins over keywords/strings inside comments)
        if lang == "python" || lang == "py" || lang == "sh" || lang == "bash" || lang == "zsh" || lang == "shell" {
            apply(pattern: #"#[^\n]*"#, color: commentColor)
        } else if lang != "json" {
            apply(pattern: #"//[^\n]*"#, color: commentColor)
            apply(pattern: #"/\*[\s\S]*?\*/"#, color: commentColor)
        }

        return result
    }
}

private struct MarkdownCodeBlock: View {
    let text: String
    let language: String
    let fontScale: ChatFontScale

    @State private var expanded = false
    @State private var wrapLines = false
    @State private var copied = false
    @State private var showLineNumbers = false

    private static let collapseLineThreshold = 25

    private var lines: [String] { text.components(separatedBy: "\n") }
    private var isLong: Bool { lines.count > Self.collapseLineThreshold }
    private var visibleText: String {
        if isLong && !expanded {
            return lines.prefix(Self.collapseLineThreshold).joined(separator: "\n")
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                if isLong {
                    Text("\(lines.count) 行")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary.opacity(0.8))
                }
                Spacer()
                Button {
                    showLineNumbers.toggle()
                } label: {
                    Text(showLineNumbers ? "隐行号" : "行号")
                        .font(.caption)
                        .foregroundStyle(showLineNumbers ? Theme.accent : Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showLineNumbers ? "隐藏代码行号" : "显示代码行号")

                Button {
                    wrapLines.toggle()
                } label: {
                    Text(wrapLines ? "横滚" : "换行")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(wrapLines ? "切换为横向滚动" : "切换为自动换行")

                Button {
                    UIPasteboard.general.string = text
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(copied ? Theme.online : Theme.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }

            let renderedSource: String = {
                guard showLineNumbers else { return visibleText }
                return visibleText.components(separatedBy: "\n").enumerated()
                    .map { String(format: "%3d │ %@", $0.offset + 1, $0.element) }
                    .joined(separator: "\n")
            }()
            if wrapLines {
                Text(CodeHighlighter.highlight(renderedSource, language: language))
                    .font(.system(size: fontScale.codeSize, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(CodeHighlighter.highlight(renderedSource, language: language))
                        .font(.system(size: fontScale.codeSize, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: true)
                }
            }

            if isLong {
                Button(expanded ? "收起代码" : "展开全部 \(lines.count) 行") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        expanded.toggle()
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.codeBG))
    }
}
