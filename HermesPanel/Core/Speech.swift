import AVFoundation
import Foundation

/// On-device Chinese TTS reader for assistant messages (C-11).
/// Uses `AVSpeechSynthesizer` directly (no gateway `audio_api`), strips Markdown & code blocks,
/// speaks at most one message at a time, and stops cleanly on conversation switch or backgrounding.
@MainActor
final class SpeechSpeaker: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    static let shared = SpeechSpeaker()

    @Published private(set) var speakingMessageID: String?

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(messageID: String, markdownText: String) {
        if speakingMessageID == messageID {
            stop()
            return
        }
        speak(messageID: messageID, markdownText: markdownText)
    }

    func speak(messageID: String, markdownText: String) {
        stop()
        let plain = Self.plainTextForSpeech(markdownText)
        guard !plain.isEmpty else { return }

        // Respect the hardware silent switch by using `.ambient`.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true, options: [])

        let utterance = AVSpeechUtterance(string: plain)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN") ?? AVSpeechSynthesisVoice(language: Locale.current.identifier)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingMessageID = messageID
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speakingMessageID = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        speakingMessageID = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speakingMessageID = nil
    }

    /// Strips fenced code blocks, inline code, links/images, and Markdown punctuation so TTS reads clean prose.
    nonisolated static func plainTextForSpeech(_ markdown: String) -> String {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        // Remove fenced code blocks ```...```
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: "", options: .regularExpression)
        // Remove inline code `...`
        text = text.replacingOccurrences(of: "`[^`]*`", with: "", options: .regularExpression)
        // Remove markdown images ![alt](url)
        text = text.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^\\)]*\\)", with: "", options: .regularExpression)
        // Replace markdown links [label](url) with label
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]*\\)", with: "$1", options: .regularExpression)
        // Strip heading markers, list bullets, blockquote markers, and emphasis symbols
        text = text.replacingOccurrences(of: "(?m)^\\s{0,3}(?:#{1,6}\\s+|[-*+]\\s+|\\d+\\.\\s+|>\\s?)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_~]+", with: "", options: .regularExpression)
        // Collapse excessive whitespace
        text = text.replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
