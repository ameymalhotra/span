import AppKit
import SwiftUI

/// Uses the macOS text system so selection, undo, spelling and rich paste work
/// on macOS 14 too. The buffer is shared; selection belongs to each text view.
@MainActor
@Observable
final class NoteFormatting {
    weak var textView: NSTextView?
    var selectedColor: NSColor = .textColor

    /// A selection changes in place, preserving its other formatting. With
    /// just a caret, the colour belongs to whatever is typed next.
    func textColor(_ color: NSColor?) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let ink = color?.usingColorSpace(.sRGB) ?? color ?? .textColor
        selectedColor = ink
        let range = view.selectedRange()
        if range.length == 0 {
            view.typingAttributes[.foregroundColor] = ink
        } else if let storage = view.textStorage {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.addAttribute(.foregroundColor, value: ink, range: NSRange(location: 0, length: text.length))
            Self.replace(in: view, range: range, with: text, selection: range)
        }
    }

    func find() {
        guard let view = textView else { return }
        view.window?.makeFirstResponder(view)
        let command = NSMenuItem()
        command.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        view.performFindPanelAction(command)
    }

    func bold() { toggle(.boldFontMask) }
    func italic() { toggle(.italicFontMask) }

    private func toggle(_ trait: NSFontTraitMask) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let range = view.selectedRange()
        let manager = NSFontManager.shared
        let current = view.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: 14)
        let removing = manager.traits(of: current).contains(trait)
        func converted(_ font: NSFont) -> NSFont {
            removing ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
        }
        if range.length == 0 { view.typingAttributes[.font] = converted(current) }
        else if let storage = view.textStorage {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, run, _ in
                text.addAttribute(.font, value: converted(value as? NSFont ?? current), range: run)
            }
            Self.replace(in: view, range: range, with: text, selection: range)
        }
    }

    func heading(_ heading: Bool) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let selection = view.selectedRange()
        let range = (view.string as NSString).paragraphRange(for: selection)
        let font = heading ? NSFont.systemFont(ofSize: 20, weight: .semibold) : NSFont.systemFont(ofSize: 14)
        if range.length == 0 {
            view.typingAttributes[.font] = font
        } else if let storage = view.textStorage {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.addAttribute(.font, value: font, range: NSRange(location: 0, length: text.length))
            Self.replace(in: view, range: range, with: text, selection: selection)
        }
    }

    func list(numbered: Bool) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let range = (view.string as NSString).paragraphRange(for: view.selectedRange())
        let style = NSMutableParagraphStyle()
        style.textLists = [NSTextList(markerFormat: numbered ? .decimal : .disc, options: 0)]
        style.headIndent = 24
        if range.length == 0 { view.typingAttributes[.paragraphStyle] = style }
        else if let storage = view.textStorage {
            let selection = view.selectedRange()
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
            Self.replace(in: view, range: range, with: text, selection: selection)
        }
    }

    func checklist() {
        guard let view = textView, view.isEditable, let storage = view.textStorage else { return }
        view.window?.makeFirstResponder(view)
        let selection = view.selectedRange()
        let range = (view.string as NSString).paragraphRange(for: selection)
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let source = text.string as NSString
        var paragraphs: [NSRange] = []
        var offset = 0
        while offset < source.length {
            let paragraph = source.paragraphRange(for: NSRange(location: offset, length: 0))
            paragraphs.append(paragraph)
            offset = NSMaxRange(paragraph)
        }
        if paragraphs.isEmpty { paragraphs = [NSRange(location: 0, length: 0)] }
        var added = 0
        for paragraph in paragraphs.reversed() {
            let line = source.substring(with: paragraph)
            if line.hasPrefix("☐ ") || line.hasPrefix("☑ ") {
                text.replaceCharacters(in: NSRange(location: paragraph.location, length: 1),
                                       with: line.hasPrefix("☐ ") ? "☑" : "☐")
            } else {
                var attributes = paragraph.length > 0 ? text.attributes(at: paragraph.location, effectiveRange: nil) : view.typingAttributes
                attributes.removeValue(forKey: .link)
                text.insert(NSAttributedString(string: "☐ ", attributes: attributes), at: paragraph.location)
                added += 2
            }
        }
        text.addAttribute(.paragraphStyle, value: NSParagraphStyle.default, range: NSRange(location: 0, length: text.length))
        let after = selection.length == 0
            ? NSRange(location: selection.location + added, length: 0)
            : NSRange(location: range.location, length: text.length)
        Self.replace(in: view, range: range, with: text, selection: after)
    }

    /// Toggle only the marker, keeping links, colours, selection and undo intact.
    static func toggleChecklist(in view: NSTextView, at index: Int) {
        guard view.isEditable, let storage = view.textStorage, index < storage.length else { return }
        let range = (view.string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let line = (view.string as NSString).substring(with: range)
        guard line.hasPrefix("☐ ") || line.hasPrefix("☑ ") else { return }
        let marker = NSRange(location: range.location, length: 1)
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: marker))
        text.replaceCharacters(in: NSRange(location: 0, length: 1), with: line.hasPrefix("☐ ") ? "☑" : "☐")
        replace(in: view, range: marker, with: text, selection: view.selectedRange())
    }

    func underline() { toggleAttribute(.underlineStyle) }
    func strikethrough() { toggleAttribute(.strikethroughStyle) }

    private func toggleAttribute(_ key: NSAttributedString.Key) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let range = view.selectedRange()
        let current = range.length > 0 ? view.textStorage?.attribute(key, at: range.location, effectiveRange: nil) : view.typingAttributes[key]
        let value = (current as? Int ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : 0
        if range.length == 0 { view.typingAttributes[key] = value }
        else if let storage = view.textStorage {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.addAttribute(key, value: value, range: NSRange(location: 0, length: text.length))
            Self.replace(in: view, range: range, with: text, selection: range)
        }
    }

    func removeList() {
        guard let view = textView, view.isEditable, let storage = view.textStorage else { return }
        view.window?.makeFirstResponder(view)
        let selection = view.selectedRange()
        let range = (view.string as NSString).paragraphRange(for: selection)
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let source = text.string as NSString
        var offset = 0
        var markers: [NSRange] = []
        while offset < source.length {
            let paragraph = source.paragraphRange(for: NSRange(location: offset, length: 0))
            let line = source.substring(with: paragraph)
            if line.hasPrefix("☐ ") || line.hasPrefix("☑ ") { markers.append(NSRange(location: offset, length: 2)) }
            offset = NSMaxRange(paragraph)
        }
        for marker in markers.reversed() { text.deleteCharacters(in: marker) }
        text.addAttribute(.paragraphStyle, value: NSParagraphStyle.default, range: NSRange(location: 0, length: text.length))
        Self.replace(in: view, range: range, with: text, selection: selection.length == 0
            ? NSRange(location: max(range.location, selection.location - markers.count * 2), length: 0)
            : NSRange(location: range.location, length: text.length))
        view.typingAttributes[.paragraphStyle] = NSParagraphStyle.default
    }

    func removeLink() {
        guard let view = textView, view.isEditable, let storage = view.textStorage else { return }
        var range = view.selectedRange()
        if range.length == 0, storage.length > 0 {
            guard storage.attribute(.link, at: min(range.location, storage.length - 1), effectiveRange: &range) != nil else { return }
        }
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        text.removeAttribute(.link, range: NSRange(location: 0, length: text.length))
        Self.replace(in: view, range: range, with: text, selection: view.selectedRange())
        view.typingAttributes.removeValue(forKey: .link)
    }

    func link(_ url: URL) {
        guard let view = textView, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let range = view.selectedRange()
        if range.length == 0 {
            let text = NSAttributedString(string: url.absoluteString, attributes: [.link: url, .font: NSFont.systemFont(ofSize: 14)])
            Self.replace(in: view, range: range, with: text,
                         selection: NSRange(location: range.location + text.length, length: 0))
        } else if let storage = view.textStorage {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            text.addAttribute(.link, value: url, range: NSRange(location: 0, length: text.length))
            Self.replace(in: view, range: range, with: text, selection: range)
        }
    }

    /// insertText adapts replacement fonts to the current typing size. Direct
    /// storage edits preserve heading sizes; explicitly register their inverse
    /// so the standard Edit → Undo command still works.
    fileprivate static func replace(in view: NSTextView, range: NSRange,
                                with text: NSAttributedString, selection: NSRange) {
        guard let storage = view.textStorage,
              view.shouldChangeText(in: range, replacementString: text.string) else { return }
        let before = storage.attributedSubstring(from: range)
        let previousSelection = view.selectedRange()
        view.undoManager?.registerUndo(withTarget: view) { target in
            MainActor.assumeIsolated {
                replace(in: target, range: NSRange(location: range.location, length: text.length),
                        with: before, selection: previousSelection)
            }
        }
        storage.replaceCharacters(in: range, with: text)
        view.didChangeText()
        view.setSelectedRange(selection)
    }
}

final class NotebookTextView: NSTextView {
    /// Use actual glyph bounds so clicking text or blank space never ticks an item.
    func checklistMarker(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, !string.isEmpty else { return nil }
        let origin = textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        let paragraph = (string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let line = (string as NSString).substring(with: paragraph)
        guard line.hasPrefix("☐ ") || line.hasPrefix("☑ ") else { return nil }
        let marker = layoutManager.glyphRange(forCharacterRange: NSRange(location: paragraph.location, length: 1), actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: marker, in: textContainer)
        return rect.contains(local) ? paragraph.location : nil
    }

    override func mouseDown(with event: NSEvent) {
        if isEditable, event.clickCount == 1,
           let marker = checklistMarker(at: convert(event.locationInWindow, from: nil)) {
            window?.makeFirstResponder(self)
            breakUndoCoalescing()
            NoteFormatting.toggleChecklist(in: self, at: marker)
            return
        }
        super.mouseDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        guard isEditable else { return }
        let selection = selectedRange()
        let paragraph = (string as NSString).paragraphRange(for: selection)
        let text = (string as NSString).substring(with: paragraph)
        guard text.hasPrefix("☐ ") || text.hasPrefix("☑ ") else {
            super.insertNewline(sender)
            return
        }
        // Return on an empty item ends the list; splitting an item starts unchecked.
        if selection.length == 0, text.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NoteFormatting.replace(in: self, range: NSRange(location: paragraph.location, length: 2),
                with: NSAttributedString(string: ""), selection: NSRange(location: paragraph.location, length: 0))
            typingAttributes[.paragraphStyle] = NSParagraphStyle.default
        } else if selection.location >= paragraph.location + 2 {
            var attributes = typingAttributes
            attributes.removeValue(forKey: .link)
            let insertion = NSAttributedString(string: "\n☐ ", attributes: attributes)
            NoteFormatting.replace(in: self, range: selection, with: insertion,
                selection: NSRange(location: selection.location + insertion.length, length: 0))
            typingAttributes = attributes
        } else { super.insertNewline(sender) }
    }
}

struct RichNoteEditor: NSViewRepresentable {
    let document: NoteDocument
    let editing: NoteEditingCoordinator
    let formatting: NoteFormatting
    let isEditable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let view = NotebookTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.usesFindBar = true
        view.isEditable = isEditable
        view.isRichText = true
        view.usesAdaptiveColorMappingForDarkAppearance = true
        view.importsGraphics = false
        view.allowsImageEditing = false
        view.isAutomaticLinkDetectionEnabled = true
        view.isContinuousSpellCheckingEnabled = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.textColor = .textColor
        view.font = .systemFont(ofSize: 14)
        view.textContainerInset = NSSize(width: 24, height: 18)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.setAccessibilityIdentifier("notes.body")
        view.setAccessibilityLabel("Note contents")
        scroll.documentView = view
        view.delegate = context.coordinator
        formatting.textView = view
        context.coordinator.load(document.richText, into: view)
        view.setSelectedRange(NSRange(location: min(document.selection.location, view.string.utf16.count), length: 0))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.scrollOffset))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        formatting.textView = view
        view.isEditable = isEditable
        // Own keystrokes have already changed the view. Only a different
        // window's edits need replacing; autosave never resets the cursor.
        if context.coordinator.lastData != document.richText {
            let selection = view.selectedRange()
            let offset = scroll.contentView.bounds.origin
            view.breakUndoCoalescing()
            view.undoManager?.removeAllActions()
            context.coordinator.load(document.richText, into: view)
            let count = view.string.utf16.count
            view.setSelectedRange(NSRange(location: min(selection.location, count), length: 0))
            scroll.contentView.scroll(to: offset)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        if let view = scroll.documentView as? NSTextView {
            coordinator.parent.document.selection = view.selectedRange()
            coordinator.parent.document.scrollOffset = scroll.contentView.bounds.origin.y
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichNoteEditor
        var lastData: Data?
        init(_ parent: RichNoteEditor) { self.parent = parent }

        func load(_ data: Data, into view: NSTextView) {
            // Keep chosen colours intact. The native text view adapts default
            // ink for dark appearance instead of replacing every colour here.
            let text = NoteBook.attributedText(data)
            view.textStorage?.setAttributedString(text)
            if text.length == 0 { view.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.textColor] }
            lastData = data
        }

        private func publishSelectionColor(from view: NSTextView) {
            let formatting = parent.formatting
            // Loading another window's edit can change selection during a
            // SwiftUI update. Read the latest colour on the next turn, so a
            // queued selection event cannot undo a newer colour choice.
            Task { @MainActor [weak formatting, weak view] in
                guard let formatting, let view, formatting.textView === view else { return }
                let color = view.typingAttributes[.foregroundColor] as? NSColor ?? .textColor
                guard !formatting.selectedColor.isEqual(color) else { return }
                formatting.selectedColor = color
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            publishSelectionColor(from: view)
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let storage = view.textStorage else { return }
            publishSelectionColor(from: view)
            do {
                let data = try NoteBook.encode(storage)
                lastData = data
                parent.document.richText = data
                parent.document.plainText = storage.string
                parent.editing.changed(parent.document)
            } catch {
                parent.document.error = "Couldn’t format this text: \(error.localizedDescription)"
            }
        }
    }
}
