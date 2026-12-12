import Foundation

enum ContextLimits {
    static let fallback = 1_048_576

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

    /// "上下文 1,048k" — the short form used in the model picker rows.
    static func limitText(forModel model: String) -> String {
        "上下文 " + kValue(limit(forModel: model))
    }

    /// "上下文 12.4k / 1,048k · 1.2%"
    static func usageText(used: Int, limit: Int) -> String {
        let safeLimit = max(limit, 1)
        let percent = Double(max(used, 0)) / Double(safeLimit) * 100
        return "上下文 \(kValue(used)) / \(kValue(safeLimit)) · \(String(format: "%.1f", percent))%"
    }

    /// Below 100k keeps one decimal ("12.4k"); larger values are truncated whole k
    /// with a grouping comma ("1,048k").
    static func kValue(_ tokens: Int) -> String {
        let thousands = Double(max(tokens, 0)) / 1000
        if tokens < 100_000 {
            let text = String(format: "%.1f", thousands)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "k"
        }
        return grouped(Int(thousands)) + "k"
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
