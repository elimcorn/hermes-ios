import AVFoundation
import Foundation
import Speech
import UIKit

/// Native iOS Speech + AVFoundation voice-to-text controller for the chat composer.
/// Writes live partial transcripts directly into the composer draft and never auto-sends.
@MainActor
final class VoiceInputController: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var isFinalizing = false
    @Published var errorMessage: String?
    @Published var showPermissionAlert = false
    @Published var permissionAlertMessage = ""

    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()

    private var initialDraft: String = ""
    private var latestTranscript: String = ""
    private var onDraftUpdate: ((String) -> Void)?
    private var maxDurationTask: Task<Void, Never>?
    private var finalizeContinuation: CheckedContinuation<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private static let maxDurationSeconds: UInt64 = 60

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    func start(initialDraft: String, onDraftUpdate: @escaping (String) -> Void) {
        guard !isListening, !isFinalizing else { return }
        self.errorMessage = nil
        self.initialDraft = initialDraft
        self.latestTranscript = ""
        self.onDraftUpdate = onDraftUpdate

        Task { [weak self] in
            guard let self else { return }
            let speechGranted = await self.requestSpeechPermission()
            guard speechGranted else {
                self.permissionAlertMessage = "请在系统设置中允许「语音识别」权限，才能使用语音输入。"
                self.showPermissionAlert = true
                return
            }
            let micGranted = await self.requestMicrophonePermission()
            guard micGranted else {
                self.permissionAlertMessage = "请在系统设置中允许「麦克风」权限，才能使用语音输入。"
                self.showPermissionAlert = true
                return
            }
            self.beginSession()
        }
    }

    /// Stops recording, waits briefly (up to 1.5s) for the final recognition result,
    /// and keeps the recognized text in the draft.
    func stopAndFinalize() async {
        guard isListening else { return }
        isFinalizing = true
        isListening = false
        maxDurationTask?.cancel()
        maxDurationTask = nil

        stopAudioCapture()
        recognitionRequest?.endAudio()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.finalizeContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.resumeFinalizeIfNeeded()
            }
        }

        cleanupRecognition()
        isFinalizing = false
    }

    /// Cancels recognition immediately and restores the pre-recording draft.
    func cancel() {
        guard isListening || isFinalizing else { return }
        let restore = initialDraft
        let callback = onDraftUpdate
        stopEverything()
        callback?(restore)
    }

    /// Stops recording cleanly (e.g. when app backgrounds or conversation switches)
    /// while keeping whatever text has already been recognized.
    func stopPreservingDraft() {
        guard isListening || isFinalizing else { return }
        stopEverything()
    }

    // MARK: - Session setup

    private func selectRecognizer() -> (SFSpeechRecognizer?, Bool) {
        // Prefer zh-CN when system is Chinese or available, then system locale, then en-US.
        let zh = Locale(identifier: "zh-CN")
        if let rec = SFSpeechRecognizer(locale: zh), rec.isAvailable {
            return (rec, false)
        }
        if let rec = SFSpeechRecognizer(locale: Locale.current), rec.isAvailable {
            return (rec, false)
        }
        if let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), rec.isAvailable {
            return (rec, true)
        }
        return (nil, false)
    }

    private func beginSession() {
        let (selected, fellBackToEnglish) = selectRecognizer()
        guard let selected else {
            errorMessage = "当前设备暂不支持语音识别"
            return
        }
        if fellBackToEnglish {
            errorMessage = "中文语音识别暂不可用，已回退为英文识别"
        }
        recognizer = selected

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "无法启动麦克风，请稍后重试"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stopAudioCapture()
            errorMessage = "录音启动失败，请重试"
            return
        }

        isListening = true
        installAudioObservers()

        recognitionTask = selected.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let transcript = result.bestTranscription.formattedString
                    if !transcript.isEmpty {
                        self.latestTranscript = transcript
                        self.pushDraft(transcript)
                    }
                    if result.isFinal {
                        self.resumeFinalizeIfNeeded()
                        if self.isListening {
                            self.stopEverything()
                        }
                    }
                }
                if let error {
                    // Ignore expected cancellation errors when the user stops manually.
                    let nsError = error as NSError
                    let isCancelled = nsError.code == 216 || nsError.code == 301
                    if !isCancelled && self.isListening {
                        self.errorMessage = "语音识别已结束，已保留当前文字"
                    }
                    self.resumeFinalizeIfNeeded()
                    if self.isListening {
                        self.stopEverything()
                    }
                }
            }
        }

        maxDurationTask?.cancel()
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.maxDurationSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self, self.isListening else { return }
            self.errorMessage = "单次语音输入已达 60 秒上限"
            await self.stopAndFinalize()
        }
    }

    private func pushDraft(_ transcript: String) {
        let base = initialDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined: String
        if base.isEmpty {
            combined = transcript
        } else {
            let sep = (initialDraft.hasSuffix(" ") || initialDraft.hasSuffix("\n")) ? "" : " "
            combined = initialDraft + sep + transcript
        }
        onDraftUpdate?(combined)
    }

    private func stopAudioCapture() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func cleanupRecognition() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        removeAudioObservers()
        onDraftUpdate = nil
    }

    private func stopEverything() {
        isListening = false
        isFinalizing = false
        maxDurationTask?.cancel()
        maxDurationTask = nil
        stopAudioCapture()
        recognitionRequest?.endAudio()
        resumeFinalizeIfNeeded()
        cleanupRecognition()
    }

    private func resumeFinalizeIfNeeded() {
        if let cont = finalizeContinuation {
            finalizeContinuation = nil
            cont.resume()
        }
    }

    // MARK: - Observers & Permissions

    private func installAudioObservers() {
        removeAudioObservers()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw),
                  type == .began else { return }
            Task { @MainActor [weak self] in
                self?.stopPreservingDraft()
            }
        }
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                self?.stopPreservingDraft()
            }
        }
    }

    private func removeAudioObservers() {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
            self.routeChangeObserver = nil
        }
    }

    private func requestSpeechPermission() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        if status == .denied || status == .restricted { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { result in
                continuation.resume(returning: result == .authorized)
            }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }
}
