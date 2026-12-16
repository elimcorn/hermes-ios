import QuickLook
import AVFoundation
import AVKit
import SwiftUI
import UIKit
import ChunUI

// MARK: - Inline Image Card (R-02)

struct InlineImageCard: View {
    let source: MediaSource
    let alt: String
    let baseURL: String
    let authToken: String?
    var maxBytes: Int64 = MediaCache.defaultMaxImageBytes

    @State private var fileURL: URL?
    @State private var thumb: UIImage?
    @State private var loading = false
    @State private var errorText: String?
    @State private var showFullScreen = false

    var body: some View {
        Group {
            if let thumb {
                Button {
                    showFullScreen = true
                } label: {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 260, maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        if let url = fileURL, let full = MediaCache.downsample(fileURL: url, maxPixel: 2048) {
                            UIImageWriteToSavedPhotosAlbum(full, nil, nil, nil)
                        } else {
                            UIImageWriteToSavedPhotosAlbum(thumb, nil, nil, nil)
                        }
                    } label: {
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                    Button { showFullScreen = true } label: {
                        Label("全屏查看", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                .accessibilityLabel("图片：\(alt.isEmpty ? "图片" : alt)")
                .accessibilityIdentifier("media.image")
            } else if loading {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.stroke.opacity(0.08))
                    .frame(width: 200, height: 140)
                    .overlay { ProgressView() }
            } else if let errorText {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .foregroundStyle(Theme.danger)
                        Text("图片加载失败")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Button("重试") {
                        Task { await load() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stroke.opacity(0.06)))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.stroke.opacity(0.06))
                    .frame(width: 200, height: 120)
            }
        }
        .task(id: source) {
            await load()
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            if let fileURL {
                FullScreenMediaImageViewer(fileURL: fileURL, title: alt.isEmpty ? "图片" : alt)
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        errorText = nil
        defer { loading = false }

        do {
            let localURL: URL
            switch source {
            case let .url(raw):
                localURL = try await MediaCache.shared.download(
                    rawURL: raw,
                    baseURL: baseURL,
                    token: authToken,
                    defaultExt: "jpg",
                    maxBytes: maxBytes
                )
            case let .dataURL(raw):
                guard let cached = MediaCache.shared.cacheDataURL(raw, maxBytes: maxBytes) else {
                    throw MediaCache.MediaError.decodeFailed
                }
                localURL = cached
            case let .base64Image(mime, payload):
                guard let cached = MediaCache.shared.cacheBase64Image(mime: mime, payload: payload, maxBytes: maxBytes) else {
                    throw MediaCache.MediaError.decodeFailed
                }
                localURL = cached
            }
            let image = await Task.detached(priority: .userInitiated) {
                MediaCache.downsample(fileURL: localURL, maxPixel: 512)
            }.value
            guard let image else { throw MediaCache.MediaError.decodeFailed }
            fileURL = localURL
            thumb = image
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct FullScreenMediaImageViewer: View {
    let fileURL: URL
    let title: String
    @Environment(\.dismiss) private var dismiss

    @State private var fullImage: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var dragOffset: CGFloat = 0


    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            if let fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(y: dragOffset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1), 4)
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale <= 1.05 else { return }
                                dragOffset = value.translation.height
                            }
                            .onEnded { value in
                                if scale <= 1.05 && abs(value.translation.height) > 120 {
                                    dismiss()
                                } else {
                                    withAnimation(.spring()) { dragOffset = 0 }
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scale = scale > 1 ? 1 : 2.5
                            lastScale = scale
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .accessibilityLabel("关闭全屏查看")
                Spacer()
                Button {
                    if let fullImage {
                        UIImageWriteToSavedPhotosAlbum(fullImage, nil, nil, nil)
                        CCToastCenter.shared.show(.success, "已保存到相册")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .accessibilityLabel("保存到相册")
                Button {
                    ChunUIBridge.presentShareSheet(items: [fileURL])
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .accessibilityLabel("分享图片")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

        }
        .task {
            fullImage = await Task.detached(priority: .userInitiated) {
                MediaCache.downsample(fileURL: fileURL, maxPixel: 2048)
            }.value
        }
    }
}

// MARK: - Inline Video Card (R-03)

struct InlineVideoCard: View {
    let source: MediaSource
    let title: String
    let baseURL: String
    let authToken: String?
    var maxBytes: Int64 = MediaCache.defaultMaxVideoBytes

    @State private var player: AVPlayer?
    @State private var loading = false
    @State private var errorText: String?
    @State private var oversized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let player {
                VideoPlayer(player: player)
                    .frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("视频：\(title)")
                    .accessibilityIdentifier("media.video")
            } else if loading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在下载视频「\(title)」…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stroke.opacity(0.06)))
            } else if oversized {
                oversizedCard
            } else {
                Button {
                    Task { await preparePlayer() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title.isEmpty ? "视频" : title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text(errorText ?? "点击缓存并播放视频")
                                .font(.caption)
                                .foregroundStyle(errorText != nil ? Theme.danger : Theme.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.stroke.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放视频 \(title)")
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private var oversizedCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("视频过大（超过上限）", systemImage: "film")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
            if let raw = source.displayURLString, let url = MediaCache.resolveURL(raw, baseURL: baseURL) {
                HStack(spacing: 12) {
                    Link("用浏览器下载", destination: url)
                        .font(.caption.weight(.semibold))
                    Button("复制链接") {
                        UIPasteboard.general.string = url.absoluteString
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stroke.opacity(0.06)))
    }

    private func preparePlayer() async {
        guard !loading, let raw = source.displayURLString else { return }
        loading = true
        errorText = nil
        oversized = false
        defer { loading = false }
        do {
            let localURL = try await MediaCache.shared.download(
                rawURL: raw,
                baseURL: baseURL,
                token: authToken,
                defaultExt: "mp4",
                maxBytes: maxBytes
            )
            let avPlayer = AVPlayer(url: localURL)
            player = avPlayer
            avPlayer.play()
        } catch let err as MediaCache.MediaError {
            if case .tooLarge = err {
                oversized = true
            } else {
                errorText = err.localizedDescription
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Inline Audio Card + Single-Active Coordinator (R-03)

@MainActor
final class AudioPlaybackCoordinator: ObservableObject {
    static let shared = AudioPlaybackCoordinator()
    @Published private(set) var activeID: String?
    private weak var activePlayer: AVPlayer?

    func register(id: String, player: AVPlayer) {
        if activeID != id {
            activePlayer?.pause()
        }
        activeID = id
        activePlayer = player
    }

    func stop(id: String) {
        if activeID == id {
            activePlayer?.pause()
            activePlayer = nil
            activeID = nil
        }
    }
}

struct InlineAudioCard: View {
    let source: MediaSource
    let title: String
    let baseURL: String
    let authToken: String?
    var maxBytes: Int64 = MediaCache.defaultMaxAudioBytes

    @ObservedObject private var coordinator = AudioPlaybackCoordinator.shared
    @State private var id = UUID().uuidString
    @State private var player: AVPlayer?
    @State private var timeObserver: Any?
    @State private var isPlaying = false
    @State private var loading = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var rate: Float = 1.0
    @State private var errorText: String?

    private static let rates: [Float] = [1.0, 1.5, 2.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    Task { await togglePlay() }
                } label: {
                    if loading {
                        ProgressView().frame(width: 32, height: 32)
                    } else {
                        Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "暂停音频" : "播放音频")
                .accessibilityIdentifier("media.audio.toggle")

                VStack(alignment: .leading, spacing: 3) {
                    Text(title.isEmpty ? "音频" : title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if duration > 0 {
                        Slider(value: Binding(
                            get: { currentTime },
                            set: { newVal in
                                currentTime = newVal
                                player?.seek(to: CMTime(seconds: newVal, preferredTimescale: 600))
                            }
                        ), in: 0...max(duration, 0.1))
                        .tint(Theme.accent)
                        HStack {
                            Text(Self.formatTime(currentTime))
                            Spacer()
                            Text(Self.formatTime(duration))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    } else if let errorText {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                            .lineLimit(2)
                    } else {
                        Text("点击缓存并播放音频")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Button {
                    cycleRate()
                } label: {
                    Text(rate == 1.0 ? "1x" : (rate == 1.5 ? "1.5x" : "2x"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.accent.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换倍速")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.stroke.opacity(0.06)))
        .onChange(of: coordinator.activeID) { _, active in
            if active != id, isPlaying {
                player?.pause()
                isPlaying = false
            }
        }
        .onDisappear {
            teardown()
        }
    }

    private func togglePlay() async {
        if isPlaying {
            player?.pause()
            isPlaying = false
            coordinator.stop(id: id)
            return
        }
        if player == nil {
            guard !loading, let raw = source.displayURLString else { return }
            loading = true
            errorText = nil
            defer { loading = false }
            do {
                let localURL = try await MediaCache.shared.download(
                    rawURL: raw,
                    baseURL: baseURL,
                    token: authToken,
                    defaultExt: "mp3",
                    maxBytes: maxBytes
                )
                let item = AVPlayerItem(url: localURL)
                let avPlayer = AVPlayer(playerItem: item)
                player = avPlayer
                if let cm = try? await item.asset.load(.duration), cm.isNumeric, cm.seconds.isFinite {
                    duration = max(cm.seconds, 0)
                }
                let observer = avPlayer.addPeriodicTimeObserver(
                    forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                    queue: .main
                ) { time in
                    Task { @MainActor in
                        currentTime = time.seconds.isFinite ? time.seconds : 0
                        if duration > 0 && currentTime >= duration - 0.1 {
                            isPlaying = false
                            coordinator.stop(id: id)
                            avPlayer.seek(to: .zero)
                        }
                    }
                }
                timeObserver = observer
            } catch {
                errorText = error.localizedDescription
                return
            }
        }
        guard let player else { return }
        coordinator.register(id: id, player: player)
        player.play()
        player.rate = rate
        isPlaying = true
    }

    private func cycleRate() {
        let idx = Self.rates.firstIndex(of: rate) ?? 0
        rate = Self.rates[(idx + 1) % Self.rates.count]
        if isPlaying { player?.rate = rate }
    }

    private func teardown() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        player?.pause()
        player = nil
        isPlaying = false
        coordinator.stop(id: id)
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Media Placeholder Card

struct MediaPlaceholderCard: View {
    let filename: String
    let reason: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 18))
                .foregroundStyle(Theme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(filename)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stroke.opacity(0.06)))
    }
}


// MARK: - C-09 Camera Capture Picker

struct CameraPickerView: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraPickerView
        init(_ parent: CameraPickerView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onImage(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - C-10 QuickLook Inline Preview (PDF / Files)

struct QuickLookPreviewView: UIViewControllerRepresentable {
    let fileURL: URL

    func makeCoordinator() -> Coordinator { Coordinator(fileURL: fileURL) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        return UINavigationController(rootViewController: ql)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let fileURL: URL
        init(fileURL: URL) { self.fileURL = fileURL }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            fileURL as NSURL
        }
    }
}
