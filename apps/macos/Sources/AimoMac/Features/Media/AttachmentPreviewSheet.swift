import AppKit
import AVKit
import PDFKit
import SwiftUI

struct AttachmentPreviewSheet: View {
    @ObservedObject var app: AppCoordinator

    @State private var localURL: URL?
    @State private var loadedImage: NSImage?
    @State private var player: AVPlayer?
    @State private var isLoading = false
    @State private var isRunningOCR = false
    @State private var ocrResultText: String?
    @State private var errorText: String?
    @State private var zoomScale: CGFloat = 1.0

    private var current: Attachment? {
        guard app.previewIndex >= 0, app.previewIndex < app.previewAttachments.count else { return nil }
        return app.previewAttachments[app.previewIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                if let current {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.filename)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text("\(AimoDateFormat.fileSize(current.size)) · \(app.previewIndex + 1)/\(app.previewAttachments.count)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()

                if current?.isImage == true, let localURL {
                    Button {
                        Task { await runImageOCR(url: localURL) }
                    } label: {
                        HStack(spacing: 4) {
                            if isRunningOCR {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "text.viewfinder")
                            }
                            Text(isRunningOCR ? "识字中…" : "提取文字")
                        }
                    }
                    .controlSize(.small)
                    .disabled(isRunningOCR)

                    Button { zoomScale = max(0.5, zoomScale - 0.25) } label: { Image(systemName: "minus.magnifyingglass") }
                        .controlSize(.small)
                    Button { zoomScale = 1.0 } label: { Text("\(Int(zoomScale * 100))%").monospacedDigit() }
                        .controlSize(.small)
                    Button { zoomScale = min(3.0, zoomScale + 0.25) } label: { Image(systemName: "plus.magnifyingglass") }
                        .controlSize(.small)
                }

                if let localURL {
                    Button("用系统打开") {
                        NSWorkspace.shared.open(localURL)
                    }
                    .controlSize(.small)
                    Button("保存副本") {
                        saveCopy(from: localURL, defaultName: current?.filename ?? "attachment")
                    }
                    .controlSize(.small)
                }

                Button("关闭") {
                    teardownPlayer()
                    app.isPreviewPresented = false
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.surface)

            Divider()

            ZStack {
                Color.black.opacity(0.9)

                if isLoading {
                    ProgressView("正在加载附件…")
                        .colorScheme(.dark)
                } else if let errorText {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.warning)
                        Text(errorText)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                } else if let current {
                    if current.isImage, let loadedImage {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: loadedImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .scaleEffect(zoomScale)
                                .padding(20)
                                .frame(minWidth: 740, minHeight: 460)
                        }
                    } else if (current.isVideo || current.isAudio), let player {
                        VideoPlayer(player: player)
                            .padding(16)
                    } else if current.isPDF, let localURL {
                        PDFKitView(url: localURL)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "doc.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(.white.opacity(0.75))
                            Text(current.filename)
                                .foregroundStyle(.white)
                            if let localURL {
                                Button("在访达中打开") {
                                    NSWorkspace.shared.open(localURL)
                                }
                                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                            }
                        }
                    }
                }

                // OCR Extracted Text Drawer
                if let ocrResultText {
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("本机 Vision 识字结果", systemImage: "text.viewfinder")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.link)
                                Spacer()
                                Button("复制全部") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(ocrResultText, forType: .string)
                                    app.showToast("已复制识别文字", style: .success)
                                }
                                .buttonStyle(AimoTintedButtonStyle())
                                Button("关闭") {
                                    self.ocrResultText = nil
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                            }
                            ScrollView {
                                Text(ocrResultText)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 140)
                        }
                        .padding(14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
                        .padding(16)
                    }
                }

                // Prev / Next overlays
                if app.previewAttachments.count > 1 {
                    HStack {
                        Button {
                            if app.previewIndex > 0 { app.previewIndex -= 1 }
                        } label: {
                            Image(systemName: "chevron.left.circle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(.white.opacity(app.previewIndex > 0 ? 0.85 : 0.25))
                        }
                        .buttonStyle(.plain)
                        .disabled(app.previewIndex <= 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])

                        Spacer()

                        Button {
                            if app.previewIndex < app.previewAttachments.count - 1 { app.previewIndex += 1 }
                        } label: {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(.white.opacity(app.previewIndex < app.previewAttachments.count - 1 ? 0.85 : 0.25))
                        }
                        .buttonStyle(.plain)
                        .disabled(app.previewIndex >= app.previewAttachments.count - 1)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .frame(width: 820, height: 560)
        .task(id: app.previewIndex) {
            await loadCurrent()
        }
        .onDisappear {
            teardownPlayer()
        }
    }

    private func teardownPlayer() {
        player?.pause()
        player = nil
    }

    private func loadCurrent() async {
        teardownPlayer()
        zoomScale = 1.0
        localURL = nil
        loadedImage = nil
        ocrResultText = nil
        errorText = nil
        guard let current, let api = app.currentAPI else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let file = try await app.mediaCache.fetchLocalFile(for: current, api: api)
            guard !Task.isCancelled else { return }
            localURL = file
            if current.isImage {
                let cg = await Task.detached(priority: .userInitiated) {
                    ImageThumbnailCache.decodeDownsampledCGImage(url: file, maxPixelSize: 2560)
                }.value
                if let cg {
                    loadedImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                } else {
                    loadedImage = NSImage(contentsOf: file)
                }
            } else if current.isVideo || current.isAudio {
                player = AVPlayer(url: file)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func runImageOCR(url: URL) async {
        isRunningOCR = true
        defer { isRunningOCR = false }
        do {
            let text = try await VisionOCR.recognizeText(from: url)
            if text.isEmpty {
                app.showToast("未在图片中识别到文字", style: .warning)
            } else {
                ocrResultText = text
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                app.showToast("识字完成并已复制到剪贴板", style: .success)
            }
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }

    private func saveCopy(from source: URL, defaultName: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
            app.showToast("已保存至 \(dest.lastPathComponent)", style: .success)
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }
}

private struct PDFKitView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}
