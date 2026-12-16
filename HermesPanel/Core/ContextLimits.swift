import Foundation

/// R-12: Estimated context window breakdown + last server-reported actual tokens.
struct ContextBreakdown: Equatable {
    let systemEstimate: Int
    let historyEstimate: Int
    let attachmentsEstimate: Int
    let draftEstimate: Int
    let limit: Int
    let actualPromptTokens: Int
    let actualCompletionTokens: Int
    var actualCacheReadTokens: Int = 0
    var actualCacheWriteTokens: Int = 0

    var estimatedTotal: Int {
        systemEstimate + historyEstimate + attachmentsEstimate + draftEstimate
    }

    var actualTotal: Int {
        actualPromptTokens + actualCompletionTokens
    }

    var hasActualUsage: Bool {
        actualTotal > 0
    }

    /// Cache hit ratio `cache_read / (input + cache_read) * 100`, or nil when no cache read data exists.
    var cacheHitPercent: Double? {
        let denom = actualPromptTokens + actualCacheReadTokens
        guard actualCacheReadTokens > 0, denom > 0 else { return nil }
        return Double(actualCacheReadTokens) / Double(denom) * 100.0
    }

    var cacheHitText: String {
        guard let pct = cacheHitPercent else { return "—" }
        return String(format: "%.1f%%", locale: Locale(identifier: "en_US_POSIX"), pct)
    }

    var displayTotal: Int {
        hasActualUsage ? max(actualTotal, draftEstimate) : estimatedTotal
    }

    var usagePercent: Double {
        let safe = Double(max(limit, 1))
        return min(100, Double(max(displayTotal, 0)) / safe * 100)
    }
}

enum ContextLimits {
    static let fallback = 1_048_576
    /// Baseline estimate for gateway system prompt & tool schema overhead.
    static let defaultSystemEstimate = 1_200
    /// Per-image vision token estimate.
    static let tokensPerImage = 1_000

    static func limit(forModel model: String) -> Int {
        let name = model.lowercased()
        if name.contains("deepseek") || name.contains("gemini") { return 1_048_576 }
        if name.contains("gpt-6") || name.contains("gpt-5") { return 400_000 }
        if name.contains("claude") { return 200_000 }
        if name.contains("glm") { return 200_000 }
        if name.contains("kimi") { return 262_144 }
        if name.contains("qwen") { return 262_144 }
        if name.contains("mimo") { return 131_072 }
        return fallback
    }

    /// A window reported by the gateway always wins over the built-in table.
    static func limit(for entry: ModelEntry?) -> Int {
        if let window = entry?.contextWindow, window > 0 { return window }
        return limit(forModel: entry?.model ?? "")
    }

    /// Rough CJK/ASCII-aware token count estimate (clearly labeled "估算" in UI).
    static func estimateTokens(for text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3000...0x303F).contains(scalar.value)
                || (0xFF00...0xFFEF).contains(scalar.value) {
                cjk += 1
            } else {
                other += 1
            }
        }
        // ~1.5 chars per token for CJK, ~4 chars per token for ASCII/Latin.
        let est = Double(cjk) / 1.5 + Double(other) / 4.0
        return max(1, Int(est.rounded()))
    }

    /// Computes a breakdown for the context inspection sheet (R-12).
    static func breakdown(conversation: Conversation?,
                          draftText: String,
                          draftAttachments: [ChatAttachment] = [],
                          model: ModelEntry?) -> ContextBreakdown {
        let maxTokens = limit(for: model)
        let messages = conversation?.messages ?? []
        var history = 0
        var attachments = 0

        for msg in messages {
            history += estimateTokens(for: msg.text) + 4
            for att in msg.attachments {
                if att.kind == .image {
                    attachments += tokensPerImage
                } else if let body = att.textBody {
                    attachments += estimateTokens(for: body)
                } else {
                    attachments += 24
                }
            }
        }

        var draft = estimateTokens(for: draftText)
        for att in draftAttachments {
            if att.kind == .image {
                attachments += tokensPerImage
            } else if let body = att.textBody {
                attachments += estimateTokens(for: body)
            } else {
                attachments += 24
            }
        }

        let sys = messages.isEmpty && draft == 0 && attachments == 0 ? 0 : defaultSystemEstimate
        return ContextBreakdown(
            systemEstimate: sys,
            historyEstimate: history,
            attachmentsEstimate: attachments,
            draftEstimate: draft,
            limit: maxTokens,
            actualPromptTokens: conversation?.promptTokens ?? 0,
            actualCompletionTokens: conversation?.completionTokens ?? 0,
            actualCacheReadTokens: conversation?.cacheReadTokens ?? 0,
            actualCacheWriteTokens: conversation?.cacheWriteTokens ?? 0
        )
    }

    /// "上下文 1,048k" — the short form.
    static func limitText(forModel model: String) -> String {
        "上下文 " + kValue(limit(forModel: model))
    }

    /// "上下文 12.4k / 1,048k · 1.2%" — both sides use the short k form.
    static func usageText(used: Int, limit: Int) -> String {
        let safeLimit = max(limit, 1)
        let percent = Double(max(used, 0)) / Double(safeLimit) * 100
        let shown = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), percent)
        return "上下文 \(kValue(max(used, 0))) / \(kValue(safeLimit)) · \(shown)%"
    }

    /// Below 100k keeps one decimal ("12.4k"); larger values are truncated whole k
    /// with a grouping comma ("1,048k").
    static func kValue(_ tokens: Int) -> String {
        let thousands = Double(max(tokens, 0)) / 1000
        if tokens < 100_000 {
            let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), thousands)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "k"
        }
        return grouped(Int(thousands)) + "k"
    }

    /// F-02 compact k/M formatting: <1000 raw, <100k 1-decimal k, <1M integer k, >=1M 1-decimal M.
    static func abbreviated(_ tokens: Int) -> String {
        let safe = max(tokens, 0)
        if safe < 1_000 {
            return "\(safe)"
        }
        if safe < 100_000 {
            let tenths = (Double(safe) / 100.0).rounded()
            let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), tenths / 10.0)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "k"
        }
        if safe < 1_000_000 {
            return "\(safe / 1000)k"
        }
        let tenths = (Double(safe) / 100_000.0).rounded()
        let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), tenths / 10.0)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "M"
    }

    static func grouped(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
