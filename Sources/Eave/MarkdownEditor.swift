import AppKit
import SwiftUI

/// 文字編輯器本體：負責在清單與核取項目前面畫出圓點和方框，並處理點方框打勾。
final class MarkdownTextView: NSTextView {
    struct Decoration {
        let markerLocation: Int
        let isCheckbox: Bool
        let done: Bool
    }

    var decorations: [Decoration] = [] {
        didSet { needsDisplay = true }
    }

    /// 這個標記第一個字元在畫面上的位置。
    private func markerRect(_ decoration: Decoration) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        let length = (string as NSString).length
        guard decoration.markerLocation < length else { return nil }
        let glyphs = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: decoration.markerLocation, length: 1),
            actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let origin = textContainerOrigin
        rect.origin.x += origin.x
        rect.origin.y += origin.y
        return rect
    }

    private func boxRect(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.minX + 1, y: rect.midY - 6.5, width: 13, height: 13)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for decoration in decorations {
            guard let rect = markerRect(decoration) else { continue }
            if decoration.isCheckbox {
                let box = boxRect(rect)
                if decoration.done {
                    NSColor.systemOrange.setFill()
                    NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5).fill()
                    // 文字檢視的座標 y 軸向下。
                    let check = NSBezierPath()
                    check.move(to: NSPoint(x: box.minX + 3.2, y: box.midY + 0.3))
                    check.line(to: NSPoint(x: box.minX + 5.6, y: box.maxY - 3.4))
                    check.line(to: NSPoint(x: box.maxX - 3, y: box.minY + 3.6))
                    check.lineWidth = 1.7
                    check.lineCapStyle = .round
                    check.lineJoinStyle = .round
                    NSColor.black.setStroke()
                    check.stroke()
                } else {
                    let outline = NSBezierPath(roundedRect: box.insetBy(dx: 0.7, dy: 0.7), xRadius: 3, yRadius: 3)
                    outline.lineWidth = 1.4
                    NSColor(white: 0.62, alpha: 1).setStroke()
                    outline.stroke()
                }
            } else {
                let dot = NSRect(x: rect.minX + 4, y: rect.midY - 2.5, width: 5, height: 5)
                NSColor(white: 0.7, alpha: 1).setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isEditable {
            let point = convert(event.locationInWindow, from: nil)
            for decoration in decorations where decoration.isCheckbox {
                guard let rect = markerRect(decoration) else { continue }
                if boxRect(rect).insetBy(dx: -4, dy: -4).contains(point) {
                    toggle(decoration)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    /// 把「- [ ] 」和「- [x] 」互換。
    private func toggle(_ decoration: Decoration) {
        let target = NSRange(location: decoration.markerLocation + 3, length: 1)
        guard target.location + target.length <= (string as NSString).length else { return }
        let replacement = decoration.done ? " " : "x"
        guard shouldChangeText(in: target, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: target, with: replacement)
        didChangeText()
    }
}

/// Markdown 即時渲染的編輯器：游標不在的那一行會把標記（#、**、`、- 、- [ ]）換成排版後的樣子。
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var editable: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // 明確使用 TextKit 1，才能查到每個字元的位置來畫圓點和方框。
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.insertionPointColor = NSColor.white
        textView.font = MarkdownStyler.baseFont
        textView.textColor = MarkdownStyler.baseColor
        textView.string = text
        textView.isEditable = editable

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.documentView = textView

        context.coordinator.storage = storage
        context.coordinator.textView = textView
        context.coordinator.restyle()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        if textView.isEditable != editable {
            textView.isEditable = editable
            context.coordinator.restyle()
        }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.undoManager?.removeAllActions()
            context.coordinator.restyle()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        var storage: NSTextStorage?
        weak var textView: MarkdownTextView?
        private var styling = false

        init(_ parent: MarkdownEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            restyle()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            restyle()
        }

        /// 在清單或核取項目的行尾按 Enter 時自動接續；空的項目再按一次 Enter 就結束清單。
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else {
                return false
            }
            let ns = textView.string as NSString
            let selection = textView.selectedRange()
            let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
            var line = ns.substring(with: lineRange)
            while line.hasSuffix("\n") || line.hasSuffix("\r") { line.removeLast() }

            var prefix = ""
            if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                prefix = "- [ ] "
            } else if line.hasPrefix("- ") {
                prefix = "- "
            }
            guard !prefix.isEmpty else { return false }
            let markerLength = (prefix as NSString).length

            if (line as NSString).length == markerLength {
                textView.insertText("", replacementRange: NSRange(location: lineRange.location, length: markerLength))
                return true
            }
            guard selection.location >= lineRange.location + markerLength else { return false }
            textView.insertText("\n" + prefix, replacementRange: selection)
            return true
        }

        func restyle() {
            // 注音／拼音組字中不能動樣式，否則會打斷輸入法。
            guard let textView, let storage = textView.textStorage,
                  !styling, !textView.hasMarkedText() else { return }
            styling = true
            let caret = textView.isEditable ? textView.selectedRange().location : -1
            textView.decorations = MarkdownStyler.apply(to: storage, caret: caret)
            textView.typingAttributes = MarkdownStyler.baseAttributes
            styling = false
        }
    }
}

enum MarkdownStyler {
    static let baseFont = NSFont.systemFont(ofSize: 13)
    static let baseColor = NSColor(white: 0.9, alpha: 1)
    private static let dimColor = NSColor(white: 0.5, alpha: 1)
    private static let markerFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 2
        return style
    }()

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: baseColor, .paragraphStyle: paragraph]
    }

    private static let hiddenAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 0.1),
        .foregroundColor: NSColor.clear,
    ]

    private static let boldRegex = try? NSRegularExpression(pattern: "\\*\\*([^*\\n]+)\\*\\*")
    private static let codeRegex = try? NSRegularExpression(pattern: "`([^`\\n]+)`")

    /// 套用樣式，並回傳要在哪些行前面畫圓點或方框。
    static func apply(to storage: NSTextStorage, caret: Int) -> [MarkdownTextView.Decoration] {
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        var decorations: [MarkdownTextView.Decoration] = []
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: full)

        var location = 0
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            if lineRange.length == 0 { break }
            var content = lineRange
            while content.length > 0 {
                let ch = ns.character(at: content.location + content.length - 1)
                if ch == 10 || ch == 13 { content.length -= 1 } else { break }
            }
            let active = caret >= content.location && caret <= content.location + content.length
            if let decoration = styleLine(ns, storage, content, active) {
                decorations.append(decoration)
            }
            location = lineRange.location + lineRange.length
        }
        storage.endEditing()
        return decorations
    }

    private static func marker(_ storage: NSTextStorage, _ range: NSRange, visible: Bool) {
        if visible {
            storage.addAttribute(.foregroundColor, value: dimColor, range: range)
        } else {
            storage.addAttributes(hiddenAttributes, range: range)
        }
    }

    private static func styleLine(_ ns: NSString, _ storage: NSTextStorage, _ content: NSRange, _ active: Bool) -> MarkdownTextView.Decoration? {
        guard content.length > 0 else { return nil }
        let line = ns.substring(with: content)
        var lineFontSize: CGFloat = 13
        var bodyStart = content.location
        var decoration: MarkdownTextView.Decoration?

        func prefixRange(_ length: Int) -> NSRange {
            NSRange(location: content.location, length: length)
        }
        func restRange(after length: Int) -> NSRange {
            NSRange(location: content.location + length, length: content.length - length)
        }
        func heading(_ size: CGFloat, _ markerLength: Int) {
            lineFontSize = size
            storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: size), range: content)
            storage.addAttribute(.foregroundColor, value: NSColor.white, range: content)
            marker(storage, prefixRange(markerLength), visible: active)
            bodyStart += markerLength
        }

        if line.hasPrefix("### ") {
            heading(14, 4)
        } else if line.hasPrefix("## ") {
            heading(16, 3)
        } else if line.hasPrefix("# ") {
            heading(20, 2)
        } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
            let done = !line.hasPrefix("- [ ] ")
            if active {
                storage.addAttribute(.font, value: markerFont, range: prefixRange(6))
                storage.addAttribute(.foregroundColor, value: dimColor, range: prefixRange(6))
            } else {
                // 前兩個字元留寬度給方框，後四個字元縮到看不見。
                storage.addAttribute(.font, value: markerFont, range: prefixRange(2))
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: prefixRange(2))
                storage.addAttribute(.kern, value: 5, range: NSRange(location: content.location + 1, length: 1))
                storage.addAttributes(hiddenAttributes, range: NSRange(location: content.location + 2, length: 4))
                decoration = MarkdownTextView.Decoration(markerLocation: content.location, isCheckbox: true, done: done)
            }
            if done {
                let rest = restRange(after: 6)
                if rest.length > 0 {
                    storage.addAttribute(.foregroundColor, value: dimColor, range: rest)
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
                }
            }
            bodyStart += 6
        } else if line.hasPrefix("- ") {
            storage.addAttribute(.font, value: markerFont, range: prefixRange(2))
            if active {
                storage.addAttribute(.foregroundColor, value: dimColor, range: prefixRange(2))
            } else {
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: prefixRange(2))
                decoration = MarkdownTextView.Decoration(markerLocation: content.location, isCheckbox: false, done: false)
            }
            bodyStart += 2
        } else if line.hasPrefix("> ") {
            storage.addAttribute(.foregroundColor, value: dimColor, range: content)
            storage.addAttribute(.obliqueness, value: 0.12, range: content)
            marker(storage, prefixRange(2), visible: active)
            bodyStart += 2
        }

        let body = NSRange(location: bodyStart, length: content.location + content.length - bodyStart)
        guard body.length > 0 else { return decoration }

        if let codeRegex {
            for match in codeRegex.matches(in: ns as String, options: [], range: body) {
                let inner = match.range(at: 1)
                storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: lineFontSize - 1, weight: .regular), range: inner)
                storage.addAttribute(.backgroundColor, value: NSColor(white: 1, alpha: 0.12), range: inner)
                marker(storage, NSRange(location: match.range.location, length: 1), visible: active)
                marker(storage, NSRange(location: match.range.location + match.range.length - 1, length: 1), visible: active)
            }
        }
        if let boldRegex {
            for match in boldRegex.matches(in: ns as String, options: [], range: body) {
                let inner = match.range(at: 1)
                storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: lineFontSize), range: inner)
                storage.addAttribute(.foregroundColor, value: NSColor.white, range: inner)
                marker(storage, NSRange(location: match.range.location, length: 2), visible: active)
                marker(storage, NSRange(location: match.range.location + match.range.length - 2, length: 2), visible: active)
            }
        }
        return decoration
    }
}
