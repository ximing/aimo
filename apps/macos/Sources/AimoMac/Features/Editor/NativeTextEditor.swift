import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// AppKit NSTextView wrapper with rock-solid Chinese IME handling, safe selection clamping,
/// wrapped placeholder text, Cmd+Return commit, Finder/browser image paste (Cmd+V), and drag-and-drop.
struct NativeTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 14.5
    var placeholder: String = "记录当下的想法…（支持 Markdown、拖入附件或 ⌘V 粘贴图片）"
    var onCommit: (() -> Void)? = nil
    var onDropFiles: (([URL]) -> Void)? = nil
    var onPasteImageData: ((Data, String) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(containerSize: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let textView = AimoNSTextView(frame: .zero, textContainer: textContainer)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = NSFont.systemFont(ofSize: fontSize)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.string = text
        textView.placeholderText = placeholder
        textView.onCommit = onCommit
        textView.onDropFiles = onDropFiles
        textView.onPasteImageData = onPasteImageData

        scrollView.documentView = textView
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? AimoNSTextView else { return }
        textView.onCommit = onCommit
        textView.onDropFiles = onDropFiles
        textView.onPasteImageData = onPasteImageData
        textView.placeholderText = placeholder
        if !textView.hasMarkedText() && textView.string != text {
            let maxLen = (text as NSString).length
            let clampedRanges: [NSValue] = textView.selectedRanges.compactMap { val in
                let r = val.rangeValue
                let loc = min(r.location, maxLen)
                let len = min(r.length, max(0, maxLen - loc))
                return NSValue(range: NSRange(location: loc, length: len))
            }
            textView.string = text
            textView.selectedRanges = clampedRanges.isEmpty ? [NSValue(range: NSRange(location: maxLen, length: 0))] : clampedRanges
            textView.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeTextEditor
        init(_ parent: NativeTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? AimoNSTextView else { return }
            if !tv.hasMarkedText() {
                parent.text = tv.string
            }
            tv.needsDisplay = true
        }
    }
}

final class AimoNSTextView: NSTextView {
    var placeholderText: String = ""
    var onCommit: (() -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var onPasteImageData: ((Data, String) -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty && !hasMarkedText() {
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byWordWrapping
            para.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.placeholderTextColor,
                .paragraphStyle: para,
            ]
            let x = textContainerInset.width + 5
            let y = textContainerInset.height
            let rect = NSRect(
                x: x,
                y: y,
                width: max(40, bounds.width - x * 2),
                height: max(24, bounds.height - y * 2)
            )
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if (event.keyCode == 36 || event.keyCode == 76),
           event.modifierFlags.contains(.command),
           !hasMarkedText() {
            onCommit?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let plainText = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Finder copies both `.fileURL` and filename `.string`; attach files when text is absent or just filename(s)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let names = urls.map(\.lastPathComponent).joined(separator: "\n")
            let stems = urls.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: "\n")
            if plainText == nil || plainText == "" || plainText == names || plainText == stems {
                onDropFiles?(urls)
                return
            }
        }

        // 2. Copied screenshots / browser images (even if pasteboard also carries an empty string or image URL)
        let hasOnlyEmptyOrImageURLText = plainText == nil
            || plainText == ""
            || (plainText?.hasPrefix("http") == true && !(plainText?.contains(" ") ?? true) && pb.types?.contains(.html) != true)
        if hasOnlyEmptyOrImageURLText {
            if let png = pb.data(forType: .png) {
                onPasteImageData?(png, "pasted-\(Int(Date().timeIntervalSince1970)).png")
                return
            }
            if let tiff = pb.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                onPasteImageData?(png, "pasted-\(Int(Date().timeIntervalSince1970)).png")
                return
            }
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pb.data(forType: .png) != nil
            || pb.data(forType: .tiff) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            onDropFiles?(urls)
            return true
        }
        if let png = pb.data(forType: .png) {
            onPasteImageData?(png, "dropped-\(Int(Date().timeIntervalSince1970)).png")
            return true
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            onPasteImageData?(png, "dropped-\(Int(Date().timeIntervalSince1970)).png")
            return true
        }
        return super.performDragOperation(sender)
    }
}
