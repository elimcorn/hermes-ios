import Foundation

enum StreamEvent: Equatable {
    case delta(String)
    case usage(prompt: Int, completion: Int, cacheRead: Int = 0, cacheWrite: Int = 0, reasoning: Int = 0)
    case served(String)
    case done
}

/// Incremental parser for OpenAI-compatible SSE frames (Hermes gateway).
/// Ignored on purpose: `: keepalive` comments, `event:`/`id:` lines, reasoning deltas,
/// and tool-progress frames that carry no `choices`.
struct SSEParser {
    private var buffer = ""

    mutating func feed(_ chunk: String) -> [StreamEvent] {
        buffer += chunk
        var events: [StreamEvent] = []
        while let index = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<index])
            buffer = String(buffer[buffer.index(after: index)...])
            events.append(contentsOf: parse(line: line))
        }
        return events
    }

    mutating func flush() -> [StreamEvent] {
        guard !buffer.isEmpty else { return [] }
        let rest = buffer
        buffer = ""
        return parse(line: rest)
    }

    private func parse(line rawLine: String) -> [StreamEvent] {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        guard line.hasPrefix("data:") else { return [] }
        let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return [] }
        if payload == "[DONE]" { return [.done] }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var events: [StreamEvent] = []
        if let served = object["model"] as? String, !served.isEmpty {
            events.append(.served(served))
        }
        if let choices = object["choices"] as? [[String: Any]],
           let delta = choices.first?["delta"] as? [String: Any],
           let content = delta["content"] as? String,
           !content.isEmpty {
            events.append(.delta(content))
        }
        if let usage = object["usage"] as? [String: Any] {
            let prompt = (usage["prompt_tokens"] as? NSNumber)?.intValue
                ?? (usage["input_tokens"] as? NSNumber)?.intValue ?? 0
            let completion = (usage["completion_tokens"] as? NSNumber)?.intValue
                ?? (usage["output_tokens"] as? NSNumber)?.intValue ?? 0
            let promptDetails = usage["prompt_tokens_details"] as? [String: Any]
            let cacheRead = (usage["cache_read_tokens"] as? NSNumber)?.intValue
                ?? (usage["cache_read_input_tokens"] as? NSNumber)?.intValue
                ?? (promptDetails?["cached_tokens"] as? NSNumber)?.intValue ?? 0
            let cacheWrite = (usage["cache_write_tokens"] as? NSNumber)?.intValue
                ?? (usage["cache_creation_input_tokens"] as? NSNumber)?.intValue ?? 0
            let reasoning = (usage["reasoning_tokens"] as? NSNumber)?.intValue ?? 0
            if prompt > 0 || completion > 0 || cacheRead > 0 || cacheWrite > 0 {
                events.append(.usage(prompt: prompt, completion: completion, cacheRead: cacheRead, cacheWrite: cacheWrite, reasoning: reasoning))
            }
        }
        return events
    }
}
