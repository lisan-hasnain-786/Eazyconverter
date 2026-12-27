import SwiftUI
#if os(iOS)
import UIKit
import GameController
#else
import AppKit
#endif

/// The whole document as one block of text, so VoiceOver users can read it with the
/// arrow keys (line, word, character), like any text area. Headings, tables and pages
/// are still reachable through custom rotors.
struct ReadingText {
    struct Mark { let range: NSRange; let label: String }

    let text: NSAttributedString
    /// Character range of each block, in block order.
    let ranges: [NSRange]
    let headings: [Mark]
    let tables: [Mark]
    let pages: [Mark]

    init(_ doc: DocumentModel) {
        let out = NSMutableAttributedString()
        var ranges: [NSRange] = []
        var headings: [Mark] = [], tables: [Mark] = [], pages: [Mark] = []

        for (i, block) in doc.blocks.enumerated() {
            let start = out.length
            // Page numbers from PDFs are layout, not content: leave them out of the text.
            if case .pageMarker = block.kind {
                ranges.append(NSRange(location: start, length: 0))
                continue
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 10
            var font = Fonts.body
            var line = block.text

            switch block.kind {
            case .heading(let level):
                font = Fonts.heading(level)
                style.paragraphSpacingBefore = level <= 2 ? 14 : 8
            case .paragraph:
                break
            case .listItem(let ordered, let number, let depth):
                let indent = CGFloat(depth) * 24
                style.firstLineHeadIndent = indent
                style.headIndent = indent + 24
                style.paragraphSpacing = 4
                line = (ordered ? "\(number). " : "• ") + block.text
            case .table(let rows, let header):
                line = block.tableLines(rows: rows, hasHeaderRow: header).joined(separator: "\n")
            case .code:
                font = Fonts.mono
            case .pageMarker(let page):
                line = "Page \(page)"
                font = Fonts.caption
            }

            if i < doc.blocks.count - 1 { line += "\n" }
            out.append(NSAttributedString(string: line, attributes: [
                .font: font,
                .foregroundColor: Fonts.textColor,
                .paragraphStyle: style
            ]))
            let range = NSRange(location: start, length: (line as NSString).length)
            ranges.append(range)

            let visible = NSRange(location: start, length: max(0, range.length - (line.hasSuffix("\n") ? 1 : 0)))
            switch block.kind {
            case .heading(let level): headings.append(Mark(range: visible, label: "\(block.text), level \(level)"))
            case .table(let rows, _): tables.append(Mark(range: visible, label: "Table, \(rows.count) rows"))
            case .pageMarker(let page): pages.append(Mark(range: visible, label: "Page \(page)"))
            default: break
            }
        }
        text = out
        self.ranges = ranges
        self.headings = headings
        self.tables = tables
        self.pages = pages
    }

    /// The block that contains a character position (for "read aloud from the cursor").
    func blockIndex(at location: Int) -> Int? {
        guard !ranges.isEmpty else { return nil }
        return ranges.firstIndex { NSLocationInRange(location, $0) } ?? (location >= text.length ? ranges.count - 1 : nil)
    }
}

extension Block {
    /// One line per table row, each saying its column names with its values.
    func tableLines(rows: [[String]], hasHeaderRow: Bool) -> [String] {
        let cols = rows.first?.count ?? 0
        // A short lead-in names the columns; each row then reads with them.
        var lines: [String] = []
        if hasHeaderRow, let headers = rows.first {
            lines.append("Table with \(cols) columns: " + headers.joined(separator: ", ") + ".")
            for r in rows.indices.dropFirst() {
                lines.append(Block.tableRowLabel(rows: rows, row: r, hasHeaderRow: true))
            }
        } else {
            for r in rows.indices {
                lines.append(Block.tableRowLabel(rows: rows, row: r, hasHeaderRow: false))
            }
        }
        return lines
    }

    /// One row, read with its column names: "Row 2 of 5. Name: Alice, Role: Editor".
    static func tableRowLabel(rows: [[String]], row r: Int, hasHeaderRow: Bool) -> String {
        let cells = rows[r]
        if hasHeaderRow {
            if r == 0 { return "Column headers: " + cells.joined(separator: ", ") }
            let headers = rows[0]
            let pairs = cells.enumerated().map { i, value in
                let name = i < headers.count && !headers[i].isEmpty ? headers[i] : "Column \(i + 1)"
                return "\(name): \(value.isEmpty ? "blank" : value)"
            }
            return "Row \(r) of \(rows.count - 1). " + pairs.joined(separator: ", ")
        }
        return "Row \(r + 1) of \(rows.count). " + cells.map { $0.isEmpty ? "blank" : $0 }.joined(separator: ", ")
    }
}

private enum Fonts {
    #if os(iOS)
    static var body: UIFont { .preferredFont(forTextStyle: .body) }
    static var caption: UIFont { .preferredFont(forTextStyle: .footnote) }
    static var mono: UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
    }
    static var textColor: UIColor { .label }
    /// Bold, and still tied to its text style, so it grows and shrinks with the
    /// person's text size while the document is open.
    static func heading(_ level: Int) -> UIFont {
        let textStyle = style(level)
        let base = UIFont.preferredFont(forTextStyle: textStyle,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        guard let bold = base.fontDescriptor.withSymbolicTraits(.traitBold) else {
            return .preferredFont(forTextStyle: textStyle)
        }
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: UIFont(descriptor: bold, size: base.pointSize))
    }
    private static func style(_ level: Int) -> UIFont.TextStyle {
        [.largeTitle, .title1, .title2, .title3, .headline, .headline][max(0, min(level, 6) - 1)]
    }
    #else
    static var body: NSFont { .preferredFont(forTextStyle: .body) }
    static var caption: NSFont { .preferredFont(forTextStyle: .footnote) }
    static var mono: NSFont { .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) }
    static var textColor: NSColor { .labelColor }
    static func heading(_ level: Int) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style(level))
        return NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.bold), size: 0) ?? base
    }
    private static func style(_ level: Int) -> NSFont.TextStyle {
        [.largeTitle, .title1, .title2, .title3, .headline, .headline][max(0, min(level, 6) - 1)]
    }
    #endif
}

// MARK: - Mac

#if os(macOS)
struct ReadingTextView: NSViewRepresentable {
    let reading: ReadingText
    @Binding var caret: Int
    @Binding var jump: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        // Editable so the arrow keys move a text cursor that VoiceOver follows;
        // every change is refused in the delegate, so the text can't be altered.
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = true
        tv.allowsUndo = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = NSSize(width: 20, height: 16)
        tv.setAccessibilityLabel("Document text, read only")
        tv.setAccessibilityHelp("Use the arrow keys to read by line, word or character. Use the rotor for headings and tables.")
        context.coordinator.load(reading, into: tv)
        context.coordinator.takeFocus(tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if context.coordinator.loaded != reading.text.string {
            context.coordinator.load(reading, into: tv)
        }
        if let location = jump {
            let r = NSRange(location: min(location, tv.string.utf16.count), length: 0)
            tv.setSelectedRange(r)
            tv.scrollRangeToVisible(r)
            tv.window?.makeFirstResponder(tv)
            DispatchQueue.main.async { jump = nil }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ReadingTextView
        var loaded = ""
        private var sources: [RotorSource] = []

        init(_ parent: ReadingTextView) { self.parent = parent }

        func load(_ reading: ReadingText, into tv: NSTextView) {
            tv.textStorage?.setAttributedString(reading.text)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            loaded = reading.text.string
            // System rotor types, not our own names, so VoiceOver's own commands for the
            // next heading and next table work here too.
            let rotors: [(NSAccessibilityCustomRotor.RotorType, [ReadingText.Mark])] = [(.heading, reading.headings), (.table, reading.tables)]
            sources = rotors.filter { !$0.1.isEmpty }.map { RotorSource(type: $0.0, marks: $0.1, textView: tv) }
            tv.setAccessibilityCustomRotors(sources.map { NSAccessibilityCustomRotor(rotorType: $0.type, itemSearchDelegate: $0) })
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            announce("Read only")
            return false
        }

        /// Puts the keyboard, and VoiceOver with it, in the document as it opens.
        /// A closing file panel gives focus back to whatever had it before, which is gone by
        /// then, so this waits for the panel and then checks that the focus stayed.
        func takeFocus(_ tv: NSTextView) {
            Task { @MainActor [weak tv] in
                var settled = 0
                for _ in 1...30 where settled < 6 {
                    guard let tv else { return }
                    if let window = tv.window, window.attachedSheet == nil {
                        // The person may already have moved on to another control.
                        let nowhere = window.firstResponder === window || window.firstResponder == nil
                        if settled == 0 || nowhere, window.firstResponder !== tv { window.makeFirstResponder(tv) }
                        settled += 1
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }

        /// Tab and Shift-Tab leave the document, like any other control. Without this,
        /// Tab counts as typing and focus gets stuck here (WCAG 2.2 SC 2.1.2).
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                leave(textView) { $0.selectNextKeyView(textView) }
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                leave(textView) { $0.selectPreviousKeyView(textView) }
                return true
            default:
                return false
            }
        }

        private func leave(_ textView: NSTextView, _ move: (NSWindow) -> Void) {
            guard let window = textView.window else { return }
            move(window)
            // With keyboard navigation off there may be nothing to move to. Let go anyway;
            // the next Tab comes back to the document.
            if window.firstResponder === textView { window.makeFirstResponder(nil) }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let location = tv.selectedRange().location
            DispatchQueue.main.async { self.parent.caret = location }
        }
    }

    /// Feeds one VoiceOver rotor (headings or tables).
    final class RotorSource: NSObject, NSAccessibilityCustomRotorItemSearchDelegate {
        let type: NSAccessibilityCustomRotor.RotorType
        let marks: [ReadingText.Mark]
        weak var textView: NSTextView?

        init(type: NSAccessibilityCustomRotor.RotorType, marks: [ReadingText.Mark], textView: NSTextView) {
            self.type = type
            self.marks = marks
            self.textView = textView
        }

        func rotor(_ rotor: NSAccessibilityCustomRotor,
                   resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
            guard let tv = textView else { return nil }
            let forward = searchParameters.searchDirection == .next
            let current = searchParameters.currentItem?.targetRange.location ?? (forward ? -1 : Int.max)
            let filter = searchParameters.filterString.lowercased()
            do {
                let path = NSTemporaryDirectory() + "rotor.txt"
                let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                try? (old + "ROTOR \(type.rawValue) direction \(searchParameters.searchDirection.rawValue) current \(String(describing: searchParameters.currentItem?.targetRange)) caret \(tv.selectedRange())" + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
            let candidates = filter.isEmpty ? marks : marks.filter { $0.label.lowercased().contains(filter) }
            guard let mark = forward ? candidates.first(where: { $0.range.location > current })
                                     : candidates.last(where: { $0.range.location < current }) else { return nil }
            let result = NSAccessibilityCustomRotor.ItemResult(targetElement: tv)
            result.targetRange = mark.range
            result.customLabel = mark.label
            return result
        }
    }
}
#endif

// MARK: - iPhone and iPad

#if os(iOS)
/// The document's text area on iPhone and iPad.
///
/// Touch only: it isn't editable, so VoiceOver reads it as plain text.
/// With a hardware keyboard: it becomes editable, because that's the only way iOS
/// gives a text cursor that the arrow keys move and VoiceOver follows. No on-screen
/// keyboard appears, and the coordinator refuses every change.
final class ReaderTextView: UITextView {
    private var keyboardObservers: [NSObjectProtocol] = []

    static var hasKeyboard: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pretendHardwareKeyboard") { return true }
        #endif
        return GCKeyboard.coalesced != nil
    }

    func prepareForReading() {
        inputView = UIView()       // never show the on-screen keyboard
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        autocorrectionType = .no
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        if #available(iOS 18.0, *) { writingToolsBehavior = .none }
        isEditable = Self.hasKeyboard
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            keyboardObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardChanged() }
            })
        }
    }

    private func keyboardChanged() {
        let editable = Self.hasKeyboard
        guard editable != isEditable else { return }
        if !editable { resignFirstResponder() }
        isEditable = editable
    }

    deinit { keyboardObservers.forEach(NotificationCenter.default.removeObserver) }

    /// Puts VoiceOver, and the keyboard if there is one, in the document as it opens.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        Task { @MainActor [weak self] in
            // Let the file picker or sheet finish closing first.
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, self.window != nil else { return }
            if self.isEditable { self.becomeFirstResponder() }
            UIAccessibility.post(notification: .screenChanged, argument: self)
        }
    }

    /// Tab and Shift-Tab leave the document, like any other control, instead of
    /// counting as typing and trapping the keyboard here (WCAG 2.2 SC 2.1.2).
    override var keyCommands: [UIKeyCommand]? {
        let leave = [UIKeyModifierFlags(), .shift].map { flags in
            let command = UIKeyCommand(input: "\t", modifierFlags: flags, action: #selector(leaveDocument))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + leave
    }

    @objc private func leaveDocument() { resignFirstResponder() }

    /// Reading and copying only.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let allowed: [Selector] = [#selector(copy(_:)), #selector(select(_:)), #selector(selectAll(_:)), #selector(leaveDocument)]
        return allowed.contains(action) && super.canPerformAction(action, withSender: sender)
    }
}

struct ReadingTextView: UIViewRepresentable {
    let reading: ReadingText
    @Binding var caret: Int
    @Binding var jump: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ReaderTextView {
        let tv = ReaderTextView()
        tv.prepareForReading()
        tv.isSelectable = true
        tv.adjustsFontForContentSizeCategory = true
        tv.backgroundColor = .systemBackground
        tv.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        tv.delegate = context.coordinator
        tv.textDropDelegate = context.coordinator
        tv.accessibilityLabel = "Document text, read only"
        tv.accessibilityHint = "Swipe up or down to read by line, word or character, or use the arrow keys. Use the rotor for headings and tables."
        context.coordinator.load(reading, into: tv)
        return tv
    }

    func updateUIView(_ tv: ReaderTextView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loaded != reading.text.string {
            context.coordinator.load(reading, into: tv)
        }
        if let location = jump {
            let r = NSRange(location: min(location, tv.text.utf16.count), length: 0)
            tv.selectedRange = r
            tv.scrollRangeToVisible(r)
            if tv.isEditable { tv.becomeFirstResponder() }
            UIAccessibility.post(notification: .layoutChanged, argument: tv)
            DispatchQueue.main.async { jump = nil }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UITextDropDelegate {
        var parent: ReadingTextView
        var loaded = ""

        init(_ parent: ReadingTextView) { self.parent = parent }

        func load(_ reading: ReadingText, into tv: UITextView) {
            tv.attributedText = reading.text
            // Setting the text leaves the cursor at the end, so reading aloud would start there.
            tv.selectedRange = NSRange(location: 0, length: 0)
            loaded = reading.text.string
            // System rotor types, so these are VoiceOver's own Headings and Tables, not a second pair.
            let rotors: [(UIAccessibilityCustomRotor.SystemRotorType, [ReadingText.Mark])] = [(.heading, reading.headings), (.table, reading.tables)]
            tv.accessibilityCustomRotors = rotors.filter { !$0.1.isEmpty }.map { type, marks in rotor(type, marks, tv) }
        }

        private func rotor(_ type: UIAccessibilityCustomRotor.SystemRotorType, _ marks: [ReadingText.Mark], _ tv: UITextView) -> UIAccessibilityCustomRotor {
            UIAccessibilityCustomRotor(systemType: type) { [weak tv] predicate in
                guard let tv else { return nil }
                let forward = predicate.searchDirection == .next
                var current = forward ? -1 : Int.max
                if let range = predicate.currentItem.targetRange {
                    current = tv.offset(from: tv.beginningOfDocument, to: range.start)
                }
                guard let mark = forward ? marks.first(where: { $0.range.location > current })
                                         : marks.last(where: { $0.range.location < current }),
                      let start = tv.position(from: tv.beginningOfDocument, offset: mark.range.location),
                      let end = tv.position(from: start, offset: mark.range.length),
                      let textRange = tv.textRange(from: start, to: end) else { return nil }
                tv.selectedRange = NSRange(location: mark.range.location, length: 0)
                tv.scrollRangeToVisible(mark.range)
                return UIAccessibilityCustomRotorItemResult(targetElement: tv, targetRange: textRange)
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            announce("Read only")
            return false
        }

        func textDroppableView(_ textDroppableView: UIView & UITextDroppable,
                               proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
            UITextDropProposal(operation: .cancel)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let location = textView.selectedRange.location
            DispatchQueue.main.async { self.parent.caret = location }
        }
    }
}
#endif
