import Foundation

struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable { case prose, code(String) }
    let id: Int
    let kind: Kind
    let text: String
}

enum MarkdownBlocks {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.components(separatedBy: "\n")
        var result: [MarkdownBlock] = []
        var buffer: [String] = []
        var fence: Character?
        var fenceLength = 0
        var language = ""
        func flush(_ kind: MarkdownBlock.Kind) {
            if !buffer.isEmpty {
                result.append(MarkdownBlock(id: result.count, kind: kind,
                                            text: buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)))
                buffer.removeAll(keepingCapacity: true)
            }
        }
        for line in lines {
            let trim = line.trimmingCharacters(in: .whitespaces)
            if let active = fence {
                if trim.allSatisfy({ $0 == active }), trim.count >= fenceLength {
                    flush(.code(language)); fence = nil
                } else { buffer.append(line) }
            } else if let first = trim.first, first == "`" || first == "~" {
                let count = trim.prefix(while: { $0 == first }).count
                if count >= 3 {
                    flush(.prose)
                    fence = first; fenceLength = count
                    language = String(trim.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                } else { buffer.append(line) }
            } else { buffer.append(line) }
        }
        flush(fence == nil ? .prose : .code(language))
        return result
    }
    static func code(in source: String) -> String {
        parse(source).compactMap { block -> String? in
            if case .code = block.kind { return block.text }; return nil
        }.joined(separator: "\n\n")
    }
    static func quote(_ text: String) -> String {
        text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n\n"
    }
}
