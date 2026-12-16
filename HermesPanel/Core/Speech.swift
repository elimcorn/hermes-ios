import AVFoundation
import Foundation
import UIKit

/// On-device Chinese TTS reader for assistant messages (C-11 & N-12).
/// Supports pause/resume, playback rate, auto-speak new replies, keep-screen-awake,
/// and next/previous message queue navigation.
@MainActor
final class SpeechSpeaker: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    static let shared = SpeechSpeaker()

    static let rateKey = "speech.rate"
    static let autoSpeakKey = "speech.autoSpeak"
    static let keepAwakeKey = "speech.keepScreenAwake"

    @Published private(set) var speakingMessageID: String?
    @Published private(set) var isPaused: Bool = false
    @Published var rate: Float {
        didSet { UserDefaults.standard.set(rate, forKey: Self.rateKey) }
    }
    @Published var autoSpeakEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSpeakEnabled, forKey: Self.autoSpeakKey) }
    }
    @Published var keepScreenAwake: Bool {
        didSet {
            UserDefaults.standard.set(keepScreenAwake, forKey: Self.keepAwakeKey)
            updateIdleTimer()
        }
    }

    var isActive: Bool { speakingMessageID != nil }

    private let synthesizer = AVSpeechSynthesizer()
    private var queue: [(id: String, text: String)] = []
    private var currentIndex: Int = 0

    override init() {
        let savedRate = UserDefaults.standard.object(forKey: Self.rateKey) as? Float
        self.rate = savedRate ?? AVSpeechUtteranceDefaultSpeechRate
        self.autoSpeakEnabled = UserDefaults.standard.bool(forKey: Self.autoSpeakKey)
        self.keepScreenAwake = UserDefaults.standard.bool(forKey: Self.keepAwakeKey)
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
        speakQueue([(id: messageID, text: markdownText)], startAt: 0)
    }

    /// N-12: Speak a list of assistant messages starting at a specific index.
    func speakQueue(_ items: [(id: String, text: String)], startAt index: Int = 0) {
        stop()
        let filtered = items.filter { !Self.plainTextForSpeech($0.text).isEmpty }
        guard !filtered.isEmpty else { return }
        queue = filtered
        currentIndex = min(max(index, 0), filtered.count - 1)
        startCurrentItem()
    }

    func togglePause() {
        guard isActive else { return }
        if isPaused {
            synthesizer.continueSpeaking()
            isPaused = false
        } else {
            synthesizer.pauseSpeaking(at: .word)
            isPaused = true
        }
        updateIdleTimer()
    }

    var canStepPrevious: Bool { currentIndex > 0 && !queue.isEmpty }
    var canStepNext: Bool { currentIndex + 1 < queue.count }

    func speakPrevious() {
        guard canStepPrevious else { return }
        currentIndex -= 1
        startCurrentItem()
    }

    func speakNext() {
        guard canStepNext else { return }
        currentIndex += 1
        startCurrentItem()
    }

    private func startCurrentItem() {
        guard queue.indices.contains(currentIndex) else {
            stop()
            return
        }
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let item = queue[currentIndex]
        let plain = Self.plainTextForSpeech(item.text)
        guard !plain.isEmpty else {
            if canStepNext {
                currentIndex += 1
                startCurrentItem()
            } else {
                stop()
            }
            return
        }

        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true, options: [])

        let utterance = AVSpeechUtterance(string: plain)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN") ?? AVSpeechSynthesisVoice(language: Locale.current.identifier)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        isPaused = false
        speakingMessageID = item.id
        updateIdleTimer()
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        queue = []
        currentIndex = 0
        isPaused = false
        speakingMessageID = nil
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && isActive && !isPaused
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if canStepNext {
            currentIndex += 1
            startCurrentItem()
        } else {
            queue = []
            currentIndex = 0
            isPaused = false
            speakingMessageID = nil
            updateIdleTimer()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        // State reset is handled by `stop()` or `startCurrentItem()`.
    }

    /// Strips fenced code blocks, inline code, links/images, and Markdown punctuation so TTS reads clean prose.
    nonisolated static func plainTextForSpeech(_ markdown: String) -> String {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "`[^`]*`", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^\\)]*\\)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s{0,3}(?:#{1,6}\\s+|[-*+]\\s+|\\d+\\.\\s+|>\\s?)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_~]+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
