#if os(macOS)
import SwiftUI
import AppKit

/// "One item at a time" on Mac: every heading, paragraph, list item and table row is its
/// own VoiceOver item.
///
/// It's AppKit because SwiftUI can't do both halves of the job. VoiceOver's heading and
/// table commands can't search rows that load lazily, and loading every row as a SwiftUI
/// view freezes the app on a long document. Here only the visible items are drawn, and the
/// list answers VoiceOver's searches itself, the way a web page does.
struct MacItemsView: NSViewRepresentable {
    let doc: DocumentModel
    /// The block that's being read aloud.
    let beingRead: Int?
    /// Set to a block's index to move the keyboard and VoiceOver there.
    @Binding var jump: Int?
    let onMove: (Int) -> Void
    let onRead: (Int) -> Void
    let onCopy: (Int) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let list = ItemListView()
        list.autoresizingMask = [.width]
        scroll.documentView = list
        list.frame = NSRect(origin: .zero, size: scroll.contentSize)
        list.load(doc)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let list = scroll.documentView as? ItemListView else { return }
        list.onMove = onMove
        list.onRead = onRead
        list.onCopy = onCopy
        list.load(doc)
        list.beingRead = beingRead
        if let block = jump {
            list.go(toBlock: block)
            DispatchQueue.main.async { jump = nil }
        }
    }
}

let axVariant = UserDefaults.standard.integer(forKey: "variant")
private var axCalls = 0
private let axStart = Date()
func axlog(_ line: String) {
    axCalls += 1
    guard axCalls < 6000 else { return }
    let t = String(format: "%.3f ", Date().timeIntervalSince(axStart))
    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "ax.txt")
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write((t + line + "\n").data(using: .utf8)!); try? h.close() }
    else { try? (t + line + "\n").write(to: url, atomically: true, encoding: .utf8) }
}

/// One line of the list: a block, or one row of a table.
private struct Item {
    enum Kind { case heading(Int), text, tableRow(first: Bool, header: Bool) }
    let block: Int
    let kind: Kind
    let spoken: String
    /// What's drawn: one string, or one for each cell of a table row.
    let cells: [NSAttributedString]
    var indent: CGFloat = 0

    var isHeading: Bool { if case .heading = kind { return true } else { return false } }
    var startsTable: Bool { if case .tableRow(let first, _) = kind { return first } else { return false } }

    static func all(in doc: DocumentModel) -> [Item] {
        var items: [Item] = []
        for (i, block) in doc.blocks.enumerated() {
            switch block.kind {
            case .pageMarker:
                break
            case .heading(let level):
                items.append(Item(block: i, kind: .heading(level), spoken: block.text, cells: [text(block.text, Fonts.heading(level))]))
            case .paragraph:
                items.append(Item(block: i, kind: .text, spoken: block.text, cells: [text(block.text, Fonts.body)]))
            case .code:
                items.append(Item(block: i, kind: .text, spoken: "Code. " + block.text, cells: [text(block.text, Fonts.mono)]))
            case .listItem(let ordered, let number, let depth):
                let line = (ordered ? "\(number). " : "• ") + block.text
                items.append(Item(block: i, kind: .text, spoken: (depth > 0 ? "Level \(depth + 1). " : "") + line,
                                  cells: [text(line, Fonts.body)], indent: CGFloat(depth) * 18))
            case .table(let rows, let hasHeader):
                for r in rows.indices {
                    let header = hasHeader && r == 0
                    let font = header ? NSFont.boldSystemFont(ofSize: Fonts.body.pointSize) : Fonts.body
                    items.append(Item(block: i, kind: .tableRow(first: r == 0, header: header),
                                      spoken: Block.tableRowLabel(rows: rows, row: r, hasHeaderRow: hasHeader),
                                      cells: rows[r].map { text($0, font) }))
                }
            }
        }
        return items
    }

    private static func text(_ string: String, _ font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: Fonts.textColor])
    }
}

final class ItemListView: NSView {
    var onMove: (Int) -> Void = { _ in }
    var onRead: (Int) -> Void = { _ in }
    var onCopy: (Int) -> Void = { _ in }
    var beingRead: Int? {
        didSet {
            guard beingRead != oldValue else { return }
            needsDisplay = true
            if let beingRead, let i = items.firstIndex(where: { $0.block == beingRead }) { scrollToVisible(frames[i]) }
        }
    }

    private var doc: DocumentModel?
    private var items: [Item] = []
    private var frames: [NSRect] = []
    private var measuredWidth: CGFloat = 0
    private var elements: [ItemElement] = []
    private(set) var current = 0 { didSet { anchor = current } }
    private var anchor = 0

    private static let margin: CGFloat = 16
    private static let gap: CGFloat = 12
    private static let cellPadding: CGFloat = 6

    func load(_ doc: DocumentModel) {
        guard self.doc != doc else { return }
        self.doc = doc
        items = Item.all(in: doc)
        elements = items.indices.map { ItemElement(list: self, index: $0) }
        current = 0
        // The view can be asked about its items before it has a width to lay them out in.
        frames = Array(repeating: .zero, count: items.count)
        measuredWidth = 0
        measure()
        needsDisplay = true
    }

    // MARK: Layout and drawing

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        measure()
    }

    private func measure() {
        guard bounds.width > 0, bounds.width != measuredWidth else { return }
        measuredWidth = bounds.width
        let width = max(80, bounds.width - 2 * Self.margin)
        var y = Self.margin
        frames = items.map { item in
            var height: CGFloat = 0
            let cellWidth = cellWidth(of: item, in: width)
            for cell in item.cells { height = max(height, Self.height(of: cell, width: cellWidth)) }
            if case .tableRow = item.kind { height += 2 * Self.cellPadding }
            if item.isHeading { y += 6 }
            let frame = NSRect(x: Self.margin, y: y, width: width, height: max(height, 14))
            y += frame.height
            if case .tableRow = item.kind { y += 1 } else { y += Self.gap }
            return frame
        }
        super.setFrameSize(NSSize(width: bounds.width, height: y + Self.margin))
    }

    private func cellWidth(of item: Item, in width: CGFloat) -> CGFloat {
        if case .tableRow = item.kind {
            return max(20, width / CGFloat(max(1, item.cells.count)) - 2 * Self.cellPadding)
        }
        return max(20, width - item.indent)
    }

    private static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    /// The first item that ends below a height.
    private func firstItem(endingBelow y: CGFloat) -> Int {
        var low = 0, high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY < y { low = mid + 1 } else { high = mid }
        }
        return low
    }

    override func draw(_ dirtyRect: NSRect) {
        var i = firstItem(endingBelow: dirtyRect.minY - 8)
        while i < items.count, frames[i].minY < dirtyRect.maxY + 8 {
            draw(items[i], in: frames[i], index: i)
            i += 1
        }
    }

    private func draw(_ item: Item, in frame: NSRect, index: Int) {
        if item.block == beingRead {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            frame.insetBy(dx: -4, dy: -2).fill()
        }
        if case .tableRow(_, let header) = item.kind {
            if header {
                NSColor.secondaryLabelColor.withAlphaComponent(0.15).setFill()
                frame.fill()
            }
            NSColor.separatorColor.setFill()
            NSRect(x: frame.minX, y: frame.maxY, width: frame.width, height: 1).fill()
            let column = frame.width / CGFloat(max(1, item.cells.count))
            for (c, cell) in item.cells.enumerated() {
                cell.draw(with: NSRect(x: frame.minX + CGFloat(c) * column, y: frame.minY, width: column, height: frame.height)
                    .insetBy(dx: Self.cellPadding, dy: Self.cellPadding), options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        } else if let line = item.cells.first {
            line.draw(with: NSRect(x: frame.minX + item.indent, y: frame.minY, width: frame.width - item.indent, height: frame.height),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        if index == current, window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: frame.insetBy(dx: -4, dy: -3), xRadius: 4, yRadius: 4)
            ring.lineWidth = 3
            ring.stroke()
        }
    }

    // MARK: Moving

    /// Puts the keyboard and VoiceOver on a block, once any closing sheet has gone.
    func go(toBlock block: Int) {
        guard let index = items.firstIndex(where: { $0.block >= block }) else { return }
        current = index
        Task { @MainActor [weak self] in
            for _ in 1...30 {
                guard let self else { return }
                if let window = self.window, window.attachedSheet == nil {
                    window.makeFirstResponder(self)
                    self.move(to: index)
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    fileprivate func move(to index: Int) {
        guard items.indices.contains(index) else { return }
        current = index
        scrollToVisible(frames[index].insetBy(dx: 0, dy: -Self.gap))
        needsDisplay = true
        onMove(items[index].block)
        NSAccessibility.post(element: elements[index], notification: .focusedUIElementChanged)
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    /// Arrow keys move, Command with them goes to an end, Return reads aloud from here.
    /// Tab isn't handled, so the window moves on to the next control.
    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.specialKey {
        case .downArrow: move(to: command ? items.count - 1 : min(current + 1, items.count - 1))
        case .upArrow: move(to: command ? 0 : max(current - 1, 0))
        case .home: move(to: 0)
        case .end: move(to: items.count - 1)
        case .carriageReturn, .enter: read(current)
        default: super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) { copyItem(current) }

    fileprivate func read(_ index: Int) { if items.indices.contains(index) { onRead(items[index].block) } }
    fileprivate func copyItem(_ index: Int) { if items.indices.contains(index) { onCopy(items[index].block) } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let i = item(at: event) { move(to: i) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = item(at: event) else { return nil }
        window?.makeFirstResponder(self)
        move(to: i)
        let menu = NSMenu()
        menu.addItem(withTitle: "Read aloud from here", action: #selector(readCurrent), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy text", action: #selector(copy(_:)), keyEquivalent: "").target = self
        return menu
    }

    @objc private func readCurrent() { read(current) }

    private func item(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        let i = firstItem(endingBelow: point.y)
        return items.indices.contains(i) ? i : nil
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    /// VoiceOver only leaves searching to the app inside a web area. In any other role it walks
    /// every item itself, which stops working in a book-length document.
    override func accessibilityRole() -> NSAccessibility.Role? { NSAccessibility.Role(rawValue: "AXWebArea") }
    override func accessibilityLabel() -> String? { "Document, one item at a time" }
    override func accessibilityChildren() -> [Any]? { axlog("all children"); return Array(elements[near]) }
    /// The items around the last place VoiceOver went.
    private var near: Range<Int> {
        guard axVariant == 2, elements.count > 500 else { return elements.indices }
        return max(0, anchor - 100)..<min(elements.count, anchor + 100)
    }
    override func accessibilityVisibleChildren() -> [Any]? {
        let visible = visibleRect
        return elements[firstItem(endingBelow: visible.minY)...].prefix { frames[$0.index].minY < visible.maxY }.map { $0 }
    }
    override var accessibilityFocusedUIElement: Any? { elements.indices.contains(current) ? elements[current] : self }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return self }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        let i = firstItem(endingBelow: local.y)
        return elements.indices.contains(i) ? elements[i] : self
    }

    // Quick answers about the children, so that nothing walks the whole list for each item.
    override func accessibilityIndex(ofChild child: Any) -> Int { { axlog("index of child"); guard let i = (child as? ItemElement)?.index, near.contains(i) else { return NSNotFound }; return i - near.lowerBound }() }
    override func accessibilityArrayAttributeCount(_ attribute: NSAccessibility.Attribute) -> Int {
        attribute == .children ? near.count : super.accessibilityArrayAttributeCount(attribute)
    }
    override func accessibilityArrayAttributeValues(_ attribute: NSAccessibility.Attribute, index: Int, maxCount: Int) -> [Any] {
        guard attribute == .children else {
            return super.accessibilityArrayAttributeValues(attribute, index: index, maxCount: maxCount)
        }
        axlog("children \(index) max \(maxCount)")
        let near = near
        guard index >= 0, index < near.count else { return [] }
        return Array(elements[(near.lowerBound + index)..<min(near.upperBound, near.lowerBound + index + maxCount)])
    }

    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] {
        super.accessibilityParameterizedAttributeNames() + Self.searches
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        answer(attribute, parameter) ?? super.accessibilityAttributeValue(attribute, forParameter: parameter)
    }

    fileprivate static let find = NSAccessibility.ParameterizedAttribute(rawValue: "AXUIElementsForSearchPredicate")
    fileprivate static let count = NSAccessibility.ParameterizedAttribute(rawValue: "AXUIElementCountForSearchPredicate")
    fileprivate static let searches = [find, count]

    /// Answers VoiceOver's "find the next heading" and the like. It's the same question it asks
    /// web pages: a kind of item, a direction, where to start and how many to return.
    fileprivate func answer(_ attribute: NSAccessibility.ParameterizedAttribute, _ parameter: Any?) -> Any? {
        guard Self.searches.contains(attribute), let query = parameter as? [String: Any] else { return nil }
        let keys = (query["AXSearchKey"] as? [String]) ?? (query["AXSearchKey"] as? String).map { [$0] } ?? []
        let text = (query["AXSearchText"] as? String)?.lowercased() ?? ""
        let limit = (query["AXResultsLimit"] as? Int) ?? -1
        let step = (query["AXDirection"] as? String) == "AXDirectionPrevious" ? -1 : 1
        let start = (query["AXStartElement"] as? ItemElement)?.index
        var found: [ItemElement] = []
        var i = start.map { $0 + step } ?? (step > 0 ? 0 : items.count - 1)
        while items.indices.contains(i), limit < 0 || found.count < limit {
            if keys.contains(where: { matches(i, $0, from: start) }), text.isEmpty || items[i].spoken.lowercased().contains(text) {
                found.append(elements[i])
            }
            i += step
        }
        axlog("search \(keys) back \(step < 0) limit \(limit) start \(start ?? -9) found \(found.first?.index ?? -9)")
        if limit == 1, let hit = found.first, !keys.contains("AXAnyTypeSearchKey") || start != nil { anchor = hit.index }
        return attribute == Self.count ? found.count as Any : found as Any
    }

    fileprivate func startsTable(_ index: Int) -> Bool { items[index].startsTable }

    private func matches(_ index: Int, _ key: String, from start: Int?) -> Bool {
        let level = item(index).level
        switch key {
        case "AXAnyTypeSearchKey": return true
        case "AXTableSearchKey": return items[index].startsTable
        case "AXHeadingSearchKey": return level != nil
        case "AXHeadingSameLevelSearchKey": return level != nil && level == start.flatMap { item($0).level }
        case "AXStaticTextSearchKey", "AXPlainTextSearchKey": return level == nil
        default:
            guard key.hasPrefix("AXHeadingLevel"), let digit = key.dropFirst("AXHeadingLevel".count).first else { return false }
            return level != nil && level == digit.wholeNumberValue
        }
    }

    fileprivate func screenFrame(of index: Int) -> NSRect {
        guard let window, frames.indices.contains(index) else { return .zero }
        return window.convertToScreen(convert(frames[index], to: nil))
    }
    fileprivate func item(_ index: Int) -> (spoken: String, level: Int?) {
        if case .heading(let level) = items[index].kind { return (items[index].spoken, level) }
        return (items[index].spoken, nil)
    }
    fileprivate func isCurrent(_ index: Int) -> Bool { index == current && window?.firstResponder === self }
}

/// What VoiceOver sees for one item.
final class ItemElement: NSAccessibilityElement {
    private weak var list: ItemListView?
    let index: Int

    init(list: ItemListView, index: Int) {
        self.list = list
        self.index = index
        super.init()
    }

    private var startsTable: Bool { list?.startsTable(index) ?? false }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityParent() -> Any? { list }
    override func accessibilityWindow() -> Any? { list?.window }
    override func accessibilityTopLevelUIElement() -> Any? { list?.window }
    override func accessibilityFrame() -> NSRect { list?.screenFrame(of: index) ?? .zero }
    /// A table's first row says it's a table. As plain text, VoiceOver's next table command
    /// steps inside it and VO-Right gets stuck there. The other rows are plain items after it,
    /// so there's never a table to interact with.
    override func accessibilityRole() -> NSAccessibility.Role? {
        axlog("role \(index)")
        if startsTable { return .table }
        return list?.item(index).level == nil ? .staticText : NSAccessibility.Role(rawValue: "AXHeading")
    }
    override func accessibilityLabel() -> String? {
        guard let item = list?.item(index), item.level != nil || startsTable else { return nil }
        return item.spoken
    }
    override func accessibilityValue() -> Any? {
        guard let item = list?.item(index) else { return nil }
        if let level = item.level { return NSNumber(value: level) }
        if startsTable { return nil }
        return item.spoken
    }
    override func isAccessibilityFocused() -> Bool { list?.isCurrent(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused, let list, !list.isCurrent(index) else { return }
        list.window?.makeFirstResponder(list)
        list.move(to: index)
    }
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] {
        super.accessibilityParameterizedAttributeNames() + ItemListView.searches
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        list?.answer(attribute, parameter) ?? super.accessibilityAttributeValue(attribute, forParameter: parameter)
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: "Read aloud from here") { [weak self] in
            guard let self else { return false }
            self.list?.read(self.index)
            return true
        }, NSAccessibilityCustomAction(name: "Copy text") { [weak self] in
            guard let self else { return false }
            self.list?.copyItem(self.index)
            return true
        }]
    }
}
#endif
