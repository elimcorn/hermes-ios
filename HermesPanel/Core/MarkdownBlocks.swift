import Foundation

enum MediaSource: Equatable, Hashable {
    case url(String)
    case dataURL(String)
    case base64Image(mime: String, payload: String)

    var displayURLString: String? {
        switch self {
        case let .url(raw): return raw
        case .dataURL, .base64Image: return nil
        }
    }
}

struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case prose
        case code(String)
        case image(source: MediaSource, alt: String)
        case video(source: MediaSource, title: String)
        case audio(source: MediaSource, title: String)
        case mediaPlaceholder(filename: String, reason: String)
    }
    let id: Int
    let kind: Kind
    let text: String
}

enum MarkdownBlocks {
    private static let supportedVideoExts: Set<String> = ["mp4", "mov", "m4v"]
    private static let unsupportedVideoExts: Set<String> = ["webm", "mkv", "avi"]
    private static let supportedAudioExts: Set<String> = ["mp3", "m4a", "wav", "aac", "caf", "flac"]
    private static let supportedImageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]

    private static let markdownImageRegex = try? NSRegularExpression(
        pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#, options: []
    )
    private static let markdownLinkRegex = try? NSRegularExpression(
        pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#, options: []
    )
    private static let bareDataImageRegex = try? NSRegularExpression(
        pattern: #"data:image/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=]+"#, options: []
    )
    private static let mediaTagRegex = try? NSRegularExpression(
        pattern: #"MEDIA:([^\s\)\]]+)"#, options: []
    )

    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.components(separatedBy: "\n")
        var result: [MarkdownBlock] = []
        var buffer: [String] = []
        var fence: Character?
        var fenceLength = 0
        var language = ""

        func appendBlock(_ kind: MarkdownBlock.Kind, text: String) {
            result.append(MarkdownBlock(id: result.count, kind: kind, text: text))
        }

        func flushProse() {
            guard !buffer.isEmpty else { return }
            let raw = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            buffer.removeAll(keepingCapacity: true)
            guard !raw.isEmpty else { return }
            extractInlineMedia(from: raw, into: &result)
        }

        func flushCode() {
            let body = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            buffer.removeAll(keepingCapacity: true)
            guard !body.isEmpty else { return }
            if let img = detectBase64Image(body) {
                appendBlock(.image(source: .base64Image(mime: img.mime, payload: img.payload), alt: "图片"), text: "")
            } else {
                appendBlock(.code(language), text: body)
            }
        }

        for line in lines {
            let trim = line.trimmingCharacters(in: .whitespaces)
            if let active = fence {
                if trim.allSatisfy({ $0 == active }), trim.count >= fenceLength {
                    flushCode()
                    fence = nil
                } else {
                    buffer.append(line)
                }
            } else if let first = trim.first, first == "`" || first == "~" {
                let count = trim.prefix(while: { $0 == first }).count
                if count >= 3 {
                    flushProse()
                    fence = first
                    fenceLength = count
                    language = String(trim.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                } else {
                    buffer.append(line)
                }
            } else {
                buffer.append(line)
            }
        }
        if fence == nil {
            flushProse()
        } else {
            flushCode()
        }
        return result
    }

    /// Detects pure base64 image payloads inside a fenced code block (PNG/JPEG/GIF/WebP, ≤5MB).
    static func detectBase64Image(_ raw: String) -> (mime: String, payload: String)? {
        let compact = raw.components(separatedBy: .whitespacesAndNewlines).joined()
        // 5MB raw ~= 6.7MB base64
        guard compact.count >= 64, compact.count <= 7_000_000 else { return nil }
        let mime: String
        if compact.hasPrefix("iVBORw0KGgo") {
            mime = "image/png"
        } else if compact.hasPrefix("/9j/") {
            mime = "image/jpeg"
        } else if compact.hasPrefix("R0lGOD") {
            mime = "image/gif"
        } else if compact.hasPrefix("UklGR") {
            mime = "image/webp"
        } else {
            return nil
        }
        let validChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard compact.unicodeScalars.allSatisfy({ validChars.contains($0) }) else { return nil }
        return (mime, compact)
    }

    private static func extractInlineMedia(from prose: String, into result: inout [MarkdownBlock]) {
        let lines = prose.components(separatedBy: "\n")
        var textLines: [String] = []

        func flushTextLines() {
            let joined = textLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            textLines.removeAll(keepingCapacity: true)
            if !joined.isEmpty {
                result.append(MarkdownBlock(id: result.count, kind: .prose, text: joined))
            }
        }

        for line in lines {
            var working = line
            var extracted: [(MarkdownBlock.Kind, String)] = []

            // 1. Markdown images ![alt](url)
            if let regex = markdownImageRegex {
                let ns = working as NSString
                let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    let alt = ns.substring(with: match.range(at: 1))
                    let url = ns.substring(with: match.range(at: 2))
                    if let kind = classifyImageURL(url, alt: alt) {
                        extracted.insert((kind, alt), at: 0)
                        working = (working as NSString).replacingCharacters(in: match.range, with: "")
                    }
                }
            }

            // 2. Markdown links [label](url) pointing to video/audio/image media
            if let regex = markdownLinkRegex {
                let ns = working as NSString
                let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    let label = ns.substring(with: match.range(at: 1))
                    let url = ns.substring(with: match.range(at: 2))
                    if let kind = classifyMediaLink(url, title: label) {
                        extracted.insert((kind, label), at: 0)
                        working = (working as NSString).replacingCharacters(in: match.range, with: "")
                    }
                }
            }

            // 3. Bare data:image/...;base64,...
            if let regex = bareDataImageRegex {
                let ns = working as NSString
                let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    let dataURL = ns.substring(with: match.range)
                    extracted.insert((.image(source: .dataURL(dataURL), alt: "图片"), "图片"), at: 0)
                    working = (working as NSString).replacingCharacters(in: match.range, with: "")
                }
            }

            // 4. Unresolved MEDIA:<path>
            if let regex = mediaTagRegex {
                let ns = working as NSString
                let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    let rawPath = ns.substring(with: match.range(at: 1))
                    if rawPath.hasPrefix("http://") || rawPath.hasPrefix("https://") || rawPath.hasPrefix("/v1/media/") {
                        if let kind = classifyMediaLink(rawPath, title: URL(fileURLWithPath: rawPath).lastPathComponent) {
                            extracted.insert((kind, ""), at: 0)
                            working = (working as NSString).replacingCharacters(in: match.range, with: "")
                            continue
                        }
                    }
                    let filename = URL(fileURLWithPath: rawPath).lastPathComponent
                    extracted.insert((.mediaPlaceholder(filename: filename.isEmpty ? "媒体文件" : filename,
                                                        reason: "无法直接预览（服务器本地路径）"), filename), at: 0)
                    working = (working as NSString).replacingCharacters(in: match.range, with: "")
                }
            }

            // 5. Bare single-URL line pointing to video/audio
            let trimmedWorking = working.trimmingCharacters(in: .whitespaces)
            if !trimmedWorking.isEmpty,
               !trimmedWorking.contains(" "),
               (trimmedWorking.hasPrefix("https://") || trimmedWorking.hasPrefix("http://") || trimmedWorking.hasPrefix("/v1/media/")),
               let kind = classifyMediaLink(trimmedWorking, title: URL(fileURLWithPath: trimmedWorking).lastPathComponent) {
                extracted.append((kind, ""))
                working = ""
            }

            if !working.trimmingCharacters(in: .whitespaces).isEmpty {
                textLines.append(working)
            }
            if !extracted.isEmpty {
                flushTextLines()
                for item in extracted {
                    result.append(MarkdownBlock(id: result.count, kind: item.0, text: item.1))
                }
            }
        }
        flushTextLines()
    }

    private static func classifyImageURL(_ raw: String, alt: String) -> MarkdownBlock.Kind? {
        let lower = raw.lowercased()
        if lower.hasPrefix("data:image/") {
            return .image(source: .dataURL(raw), alt: alt.isEmpty ? "图片" : alt)
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("/v1/media/") || lower.hasPrefix("cache://") {
            return .image(source: .url(raw), alt: alt.isEmpty ? "图片" : alt)
        }
        return nil
    }

    private static func classifyMediaLink(_ raw: String, title: String) -> MarkdownBlock.Kind? {
        let lower = raw.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("/v1/media/") || lower.hasPrefix("cache://") else {
            return nil
        }
        let pathPart = raw.components(separatedBy: "?").first ?? raw
        let ext = URL(fileURLWithPath: pathPart).pathExtension.lowercased()
        let filename = URL(fileURLWithPath: pathPart).lastPathComponent
        let label = title.isEmpty ? (filename.isEmpty ? "媒体文件" : filename) : title
        if supportedVideoExts.contains(ext) {
            return .video(source: .url(raw), title: label)
        }
        if unsupportedVideoExts.contains(ext) {
            return .mediaPlaceholder(filename: label, reason: "暂不支持 .\(ext) 视频格式，请用浏览器下载查看")
        }
        if supportedAudioExts.contains(ext) {
            return .audio(source: .url(raw), title: label)
        }
        if supportedImageExts.contains(ext) && (lower.hasPrefix("/v1/media/") || lower.contains("/v1/media/")) {
            return .image(source: .url(raw), alt: label)
        }
        if ext.isEmpty && (lower.hasPrefix("/v1/media/") || lower.contains("/v1/media/")) {
            return .image(source: .url(raw), alt: label)
        }
        return nil
    }

    /// Offloads inline `data:image/...;base64,...` strings into `MediaCache` before
    /// persisting a message so `state.json` never balloons with raw base64.
    static func offloadDataURLsForPersistence(_ text: String, cache: MediaCache = .shared) -> String {
        guard text.contains("data:image/"), let regex = bareDataImageRegex else { return text }
        var result = text
        let ns = result as NSString
        let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let dataURL = ns.substring(with: match.range)
            if let fileURL = cache.cacheDataURL(dataURL) {
                result = (result as NSString).replacingCharacters(
                    in: match.range,
                    with: "cache://\(fileURL.lastPathComponent)"
                )
            }
        }
        return result
    }

    static func code(in source: String) -> String {
        parse(source).compactMap { block -> String? in
            if case .code = block.kind { return block.text }
            return nil
        }.joined(separator: "\n\n")
    }

    static func quote(_ text: String) -> String {
        text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n\n"
    }
}
