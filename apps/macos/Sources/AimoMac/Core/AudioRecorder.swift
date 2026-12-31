import AVFoundation
import Combine
import Foundation

/// Native macOS microphone recorder producing compact AAC (.m4a) files compatible with Aimo Cloud ASR.
@MainActor
final class AudioRecorderManager: ObservableObject {
    @Published private(set) var isRecording: Bool = false
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var meterLevel: Float = 0
    @Published private(set) var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var outputURL: URL?
    private var meterTimer: Timer?
    private var startedAt: Date?

    func startRecording() async -> Bool {
        errorMessage = nil
        guard !isRecording else { return true }

        let granted = await requestMicrophonePermission()
        guard granted else {
            errorMessage = "未获得麦克风权限，请在「系统设置 → 隐私与安全性 → 麦克风」中允许 AIMO。"
            return false
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aimo-recordings", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let stamp = Int(Date().timeIntervalSince1970)
            let dest = dir.appendingPathComponent("voice-\(stamp).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                AVEncoderBitRateKey: 64_000,
            ]
            let rec = try AVAudioRecorder(url: dest, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.prepareToRecord(), rec.record() else {
                throw AimoError.storage("无法启动系统麦克风录音。")
            }
            recorder = rec
            outputURL = dest
            startedAt = Date()
            elapsedSeconds = 0
            meterLevel = 0
            isRecording = true

            meterTimer?.invalidate()
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.pollMeter()
                }
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            cleanupTempFile()
            return false
        }
    }

    func stopRecording() -> URL? {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        meterLevel = 0
        let url = outputURL
        outputURL = nil
        startedAt = nil
        if let url, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    func cancelRecording() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        elapsedSeconds = 0
        meterLevel = 0
        startedAt = nil
        cleanupTempFile()
    }

    private func cleanupTempFile() {
        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
            outputURL = nil
        }
    }

    private func pollMeter() {
        guard let recorder, isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0) // -160 ... 0 dB
        let clamped = max(-55, min(0, power))
        meterLevel = (clamped + 55) / 55
        if let startedAt {
            elapsedSeconds = Date().timeIntervalSince(startedAt)
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    static func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
