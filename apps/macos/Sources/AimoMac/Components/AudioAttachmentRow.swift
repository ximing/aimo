import AppKit
import AVFoundation
import Combine
import SwiftUI

/// Separate progress publisher observed ONLY by the single active AudioAttachmentRow,
/// preventing 6.6Hz playback ticks from re-rendering all other audio cards on screen.
@MainActor
final class InlineAudioProgress: ObservableObject {
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0

    func reset() {
        currentTime = 0
        duration = 0
    }
}

/// Single shared inline audio playback controller with AVAudioPlayer + AVPlayer fallback
/// and per-attachment error surfacing.
@MainActor
final class InlineAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = InlineAudioPlayer()

    let progress = InlineAudioProgress()

    @Published private(set) var activeAttachmentId: String?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isLoadingId: String?
    @Published private(set) var errorByAttachmentId: [String: String] = [:]
    @Published private(set) var localURLByAttachmentId: [String: URL] = [:]

    private var audioPlayer: AVAudioPlayer?
    private var avPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var timer: Timer?

    func toggle(attachment: Attachment, api: AimoAPI?, mediaCache: MediaCache) async {
        errorByAttachmentId[attachment.attachmentId] = nil

        if activeAttachmentId == attachment.attachmentId {
            if let audioPlayer {
                if audioPlayer.isPlaying {
                    audioPlayer.pause()
                    isPlaying = false
                    timer?.invalidate()
                } else {
                    audioPlayer.play()
                    isPlaying = true
                    startProgressTimer()
                }
                return
            }
            if let avPlayer {
                if isPlaying {
                    avPlayer.pause()
                    isPlaying = false
                    timer?.invalidate()
                } else {
                    avPlayer.play()
                    isPlaying = true
                    startProgressTimer()
                }
                return
            }
        }

        stop()
        guard let api else {
            errorByAttachmentId[attachment.attachmentId] = "需要登录后播放音频"
            return
        }
        isLoadingId = attachment.attachmentId
        defer { if isLoadingId == attachment.attachmentId { isLoadingId = nil } }

        do {
            let localURL = try await mediaCache.fetchLocalFile(for: attachment, api: api)
            localURLByAttachmentId[attachment.attachmentId] = localURL

            // 1. Prefer lightweight AVAudioPlayer for local AAC/MP3/WAV/M4A
            if let player = try? AVAudioPlayer(contentsOf: localURL), player.prepareToPlay(), player.play() {
                self.audioPlayer = player
                player.delegate = self
                self.activeAttachmentId = attachment.attachmentId
                self.progress.duration = player.duration > 0 ? player.duration : (attachment.properties?.duration ?? 0)
                self.progress.currentTime = 0
                self.isPlaying = true
                startProgressTimer()
                return
            }

            // 2. Fallback to AVPlayer for broader container/codec support
            let item = AVPlayerItem(url: localURL)
            let fallbackPlayer = AVPlayer(playerItem: item)
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.isPlaying = false
                    self?.progress.currentTime = 0
                    self?.timer?.invalidate()
                }
            }
            fallbackPlayer.play()
            self.avPlayer = fallbackPlayer
            self.activeAttachmentId = attachment.attachmentId
            let loadedDur = (try? await item.asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let safeDur = (loadedDur.isFinite && loadedDur > 0) ? loadedDur : (attachment.properties?.duration ?? 0)
            self.progress.duration = safeDur
            self.progress.currentTime = 0
            self.isPlaying = true
            startProgressTimer()
        } catch {
            errorByAttachmentId[attachment.attachmentId] = "无法内联播放：\(error.localizedDescription)"
        }
    }

    func seek(attachmentId: String, fraction: Double) {
        guard activeAttachmentId == attachmentId, progress.duration > 0 else { return }
        let target = max(0, min(progress.duration, progress.duration * fraction))
        if let audioPlayer {
            audioPlayer.currentTime = target
        } else if let avPlayer {
            avPlayer.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        }
        progress.currentTime = target
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        audioPlayer?.stop()
        audioPlayer = nil
        avPlayer?.pause()
        avPlayer = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        activeAttachmentId = nil
        isPlaying = false
        progress.reset()
    }

    private func startProgressTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let audioPlayer = self.audioPlayer {
                    self.progress.currentTime = audioPlayer.currentTime
                    if !audioPlayer.isPlaying {
                        self.isPlaying = false
                        self.timer?.invalidate()
                    }
                } else if let avPlayer = self.avPlayer {
                    let secs = CMTimeGetSeconds(avPlayer.currentTime())
                    if secs.isFinite && secs >= 0 {
                        self.progress.currentTime = secs
                    }
                    if let item = avPlayer.currentItem, item.status == .failed {
                        if let id = self.activeAttachmentId {
                            self.errorByAttachmentId[id] = "当前系统不支持直接解码该音频格式，可点右侧用系统打开。"
                        }
                        self.stop()
                    }
                }
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.progress.currentTime = 0
            self.timer?.invalidate()
        }
    }
}

/// Compact inline audio capsule matching Web's AudioItem aesthetic, with isolated progress ticks,
/// visible error recovery, and expandable speech transcript.
struct AudioAttachmentRow: View {
    let attachment: Attachment
    let api: AimoAPI?
    let mediaCache: MediaCache
    var compact: Bool = false

    @ObservedObject private var audio = InlineAudioPlayer.shared
    @State private var showTranscript = false

    private var isActive: Bool { audio.activeAttachmentId == attachment.attachmentId }
    private var isLoading: Bool { audio.isLoadingId == attachment.attachmentId }
    private var isPlaying: Bool { isActive && audio.isPlaying }
    private var errorText: String? { audio.errorByAttachmentId[attachment.attachmentId] }
    private var transcriptText: String? {
        let t = attachment.properties?.transcript?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t?.isEmpty == false) ? t : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Button {
                    Task { await audio.toggle(attachment: attachment, api: api, mediaCache: mediaCache) }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isPlaying ? Theme.accent : Theme.accentSoft)
                            .frame(width: 28, height: 28)
                        if isLoading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isPlaying ? .white : Theme.link)
                                .offset(x: isPlaying ? 0 : 1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(isPlaying ? "暂停播放" : "内联播放音频")

                if isActive {
                    ActiveAudioProgressView(
                        filename: attachment.filename,
                        fallbackSize: attachment.size,
                        attachmentId: attachment.attachmentId,
                        progress: audio.progress
                    )
                } else {
                    IdleAudioProgressView(
                        filename: attachment.filename,
                        duration: attachment.properties?.duration ?? 0,
                        fallbackSize: attachment.size
                    )
                }

                if transcriptText != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showTranscript.toggle()
                        }
                    } label: {
                        Text(showTranscript ? "收起转写" : "转写")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.link)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Theme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: compact ? 310 : 440, alignment: .leading)
            .background(isActive ? Theme.accentSoft.opacity(0.45) : Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isActive ? Theme.accent.opacity(0.45) : Theme.hairline, lineWidth: 1)
            )

            if let errorText {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warning)
                    Text(errorText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if let localURL = audio.localURLByAttachmentId[attachment.attachmentId] {
                        Button("系统打开") {
                            NSWorkspace.shared.open(localURL)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.link)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: compact ? 310 : 440, alignment: .leading)
                .background(Theme.warningBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if showTranscript, let transcriptText {
                Text(transcriptText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: compact ? 310 : 440, alignment: .leading)
                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}

private struct IdleAudioProgressView: View {
    let filename: String
    let duration: TimeInterval
    let fallbackSize: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(filename)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(duration > 0 ? AudioRecorderManager.formattedDuration(duration) : AimoDateFormat.fileSize(fallbackSize))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
            Capsule()
                .fill(Theme.border)
                .frame(height: 3.5)
                .padding(.vertical, 1.25)
        }
    }
}

private struct ActiveAudioProgressView: View {
    let filename: String
    let fallbackSize: Int64
    let attachmentId: String
    @ObservedObject var progress: InlineAudioProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(filename)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(timeLabel)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
            GeometryReader { geo in
                let ratio = progress.duration > 0 ? min(1, progress.currentTime / progress.duration) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.border).frame(height: 3.5)
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(0, geo.size.width * ratio), height: 3.5)
                }
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    guard geo.size.width > 0 else { return }
                    InlineAudioPlayer.shared.seek(attachmentId: attachmentId, fraction: loc.x / geo.size.width)
                }
            }
            .frame(height: 6)
        }
    }

    private var timeLabel: String {
        if progress.duration > 0 {
            return "\(AudioRecorderManager.formattedDuration(progress.currentTime)) / \(AudioRecorderManager.formattedDuration(progress.duration))"
        }
        return AimoDateFormat.fileSize(fallbackSize)
    }
}
