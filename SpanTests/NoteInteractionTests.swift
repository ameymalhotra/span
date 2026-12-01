import AppKit
import SwiftData
import Testing
@testable import Span

@MainActor
@Suite("Notebook interactions", .serialized)
struct NoteInteractionTests {
    private func editor(_ text: String) -> NotebookTextView {
        let view = NotebookTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.isRichText = true
        view.isEditable = true
        view.font = .systemFont(ofSize: 14)
        view.string = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return view
    }

    @Test("checkbox glyphs are clickable; text and blank space are not")
    func markerHitTesting() throws {
        let view = editor("☐ First\n☑ Second\nOrdinary text")
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        func point(_ index: Int) -> NSPoint {
            let range = layout.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: range, in: container)
            return NSPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
        }
        #expect(view.checklistMarker(at: point(0)) == 0)
        #expect(view.checklistMarker(at: point(8)) == 8)
        #expect(view.checklistMarker(at: point(3)) == nil)
        #expect(view.checklistMarker(at: point(18)) == nil)
        #expect(view.checklistMarker(at: NSPoint(x: 350, y: point(0).y)) == nil)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(point(0), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        view.mouseDown(with: event)
        #expect(view.string == "☑ First\n☑ Second\nOrdinary text")
        #expect(NoteBook.attributedText(try NoteBook.encode(try #require(view.textStorage))).string == view.string)
    }

    @Test("Return continues a checklist, splits items, and exits an empty item")
    func checklistReturn() {
        let view = editor("☑ Read paper")
        view.insertNewline(nil)
        #expect(view.string == "☑ Read paper\n☐ ")
        view.insertNewline(nil)
        #expect(view.string == "☑ Read paper\n")
        view.insertText("Summary", replacementRange: view.selectedRange())
        #expect(view.string == "☑ Read paper\nSummary")
        let split = editor("☐ Read paper")
        split.setSelectedRange(NSRange(location: 7, length: 0))
        split.insertNewline(nil)
        #expect(split.string == "☐ Read \n☐ paper")
        #expect(split.selectedRange().location == 10)
    }

    @Test("selected paragraphs become individual checklist items without losing rich text")
    func multiParagraphChecklist() throws {
        let view = editor("First\nSecond\nThird")
        let url = try #require(URL(string: "https://example.com"))
        view.textStorage?.addAttribute(.link, value: url, range: NSRange(location: 6, length: 6))
        view.setSelectedRange(NSRange(location: 0, length: 12))
        let formatting = NoteFormatting()
        formatting.textView = view
        formatting.checklist()
        #expect(view.string == "☐ First\n☐ Second\nThird")
        #expect(view.textStorage?.attribute(.link, at: 10, effectiveRange: nil) != nil)
        formatting.removeList()
        #expect(view.string == "First\nSecond\nThird")
        #expect(view.textStorage?.attribute(.link, at: 6, effectiveRange: nil) != nil)
    }

    @Test("checklist changes preserve the caret and support undo and redo")
    func toggleUndo() throws {
        let view = HistoryNotebookView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.string = "☐ Read paper"
        view.setSelectedRange(NSRange(location: 5, length: 3))
        view.history.groupsByEvent = false
        view.history.beginUndoGrouping()
        NoteFormatting.toggleChecklist(in: view, at: 0)
        view.history.endUndoGrouping()
        #expect(view.string == "☑ Read paper")
        #expect(view.selectedRange() == NSRange(location: 5, length: 3))
        view.history.undo()
        #expect(view.string == "☐ Read paper")
        view.history.redo()
        #expect(view.string == "☑ Read paper")
    }

    @Test("read-only editors reject formatting and checklist toggles")
    func readOnly() {
        let view = editor("☐ Keep me")
        view.isEditable = false
        let formatting = NoteFormatting()
        formatting.textView = view
        formatting.checklist()
        formatting.bold()
        NoteFormatting.toggleChecklist(in: view, at: 0)
        view.insertNewline(nil)
        #expect(view.string == "☐ Keep me")
    }

    @Test("underline, strikethrough and removing links preserve text")
    func inlineFormatting() throws {
        let view = editor("Reference")
        view.setSelectedRange(NSRange(location: 0, length: 9))
        let formatting = NoteFormatting()
        formatting.textView = view
        formatting.link(try #require(URL(string: "https://example.com")))
        formatting.underline()
        formatting.strikethrough()
        let restored = NoteBook.attributedText(try NoteBook.encode(try #require(view.textStorage)))
        #expect(restored.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == 1)
        #expect(restored.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) as? Int == 1)
        formatting.removeLink()
        #expect(view.textStorage?.attribute(.link, at: 0, effectiveRange: nil) == nil)
        #expect(view.string == "Reference")
    }

    @Test("duplicate keeps formatting and creates an independent note without log links")
    func duplicate() throws {
        let container = try TestStore.inMemory()
        let context = container.mainContext
        let tab = try #require(try LogBook.createTab(name: "Project", in: context))
        let original = try NoteBook.create(in: tab, context: context)
        let coordinator = NoteEditingCoordinator(context: context)
        let draft = coordinator.document(for: original)
        draft.title = "Plan"
        draft.plainText = "☑ Done"
        draft.richText = try NoteBook.encode(NSAttributedString(string: draft.plainText))
        coordinator.changed(draft)
        try coordinator.flush(original.id)
        let copy = try NoteBook.duplicate(original, in: context)
        #expect(copy.id != original.id)
        #expect(copy.title == "Plan copy")
        #expect(copy.richText == original.richText)
        #expect(copy.plainText == original.plainText)
        #expect(copy.entries.isEmpty)
        #expect(tab.notes.count == 2)
        try LogBook.setArchived(tab, true, in: context)
        #expect(throws: NoteBook.WriteError.self) { try NoteBook.duplicate(original, in: context) }
        #expect(tab.notes.count == 2)
    }
}

@MainActor
private final class HistoryNotebookView: NSTextView {
    let history = UndoManager()
    override var undoManager: UndoManager? { history }
}
