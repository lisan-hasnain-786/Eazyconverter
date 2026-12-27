#if os(macOS)
import SwiftUI
import AppKit

/// "One item at a time" on Mac: every heading, paragraph, list item and table row is its
/// own VoiceOver item.
///
/// It's AppKit because SwiftUI can't do both halves of the job. VoiceOver's heading and
/// table commands can't search rows that load lazily, and loading every row as a SwiftUI
/// view freezes the app on a long document. Here only the visible items are drawn, and
/// VoiceOver still knows about all of them.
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
func axlog(_ line: String) {
    axCalls += 1
    guard axCalls < 4000 else { return }
    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "ax.txt")
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close() }
    else { try? (line + "\n").write(to: url, atomically: true, encoding: .utf8) }
}

/// One line of the list: a block, or one row of a table.
private struct Item {
    enum Kind { case heading(Int), text, tableRow(first: Bool, header: Bool), tableStart }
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
                if axVariant == 4 {
                    items.append(Item(block: i, kind: .tableStart, spoken: "\(rows.count) rows, \(rows.first?.count ?? 0) columns", cells: []))
                }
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
    private var rotors: [NSAccessibilityCustomRotor] = []
    private var rotorSources: [ItemRotorSource] = []
    private(set) var current = 0

    private static let margin: CGFloat = 16
    private static let gap: CGFloat = 12
    private static let cellPadding: CGFloat = 6

    func load(_ doc: DocumentModel) {
        guard self.doc != doc else { return }
        self.doc = doc
        items = Item.all(in: doc)
        elements = items.indices.map { ItemElement(list: self, index: $0) }
        rotorSources = [(NSAccessibilityCustomRotor.RotorType.heading, items.indices.filter { items[$0].isHeading }),
                        (.table, items.indices.filter { items[$0].startsTable })]
            .filter { !$0.1.isEmpty }
            .map { ItemRotorSource(type: $0.0, stops: $0.1, list: self) }
        rotors = rotorSources.map { NSAccessibilityCustomRotor(rotorType: $0.type, itemSearchDelegate: $0) }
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
    override func accessibilityRole() -> NSAccessibility.Role? { axVariant == 3 ? NSAccessibility.Role(rawValue: "AXWebArea") : .group }
    override func accessibilityLabel() -> String? { "Document, one item at a time" }
    override func accessibilityChildren() -> [Any]? { axlog("all children"); return elements }
    override func accessibilityVisibleChildren() -> [Any]? {
        let visible = visibleRect
        return elements[firstItem(endingBelow: visible.minY)...].prefix { frames[$0.index].minY < visible.maxY }.map { $0 }
    }
    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] { axlog("list rotors"); return rotors }
    override var accessibilityFocusedUIElement: Any? { elements.indices.contains(current) ? elements[current] : self }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return self }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        let i = firstItem(endingBelow: local.y)
        return elements.indices.contains(i) ? elements[i] : self
    }

    fileprivate func element(at index: Int) -> ItemElement { elements[index] }
    fileprivate func screenFrame(of index: Int) -> NSRect {
        guard let window, frames.indices.contains(index) else { return .zero }
        return window.convertToScreen(convert(frames[index], to: nil))
    }
    fileprivate func isTableStart(_ index: Int) -> Bool { if case .tableStart = items[index].kind { return true } else { return false } }

    // Quick answers, so that nothing walks the whole list for each item.
    override func accessibilityIndex(ofChild child: Any) -> Int { (child as? ItemElement)?.index ?? NSNotFound }
    override func accessibilityArrayAttributeCount(_ attribute: NSAccessibility.Attribute) -> Int {
        if attribute == .children { axlog("count children"); return elements.count }
        return super.accessibilityArrayAttributeCount(attribute)
    }
    override func accessibilityArrayAttributeValues(_ attribute: NSAccessibility.Attribute, index: Int, maxCount: Int) -> [Any] {
        if attribute == .children {
            axlog("children \(index) max \(maxCount)")
            guard index < elements.count else { return [] }
            return Array(elements[index..<min(elements.count, index + maxCount)])
        }
        return super.accessibilityArrayAttributeValues(attribute, index: index, maxCount: maxCount)
    }
    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] {
        super.accessibilityParameterizedAttributeNames() + searchNames
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        search(attribute, parameter) ?? super.accessibilityAttributeValue(attribute, forParameter: parameter)
    }
    fileprivate var searchNames: [NSAccessibility.ParameterizedAttribute] {
        axVariant == 2 || axVariant == 3 ? [.init(rawValue: "AXUIElementsForSearchPredicate"), .init(rawValue: "AXUIElementCountForSearchPredicate")] : []
    }
    fileprivate func search(_ attribute: NSAccessibility.ParameterizedAttribute, _ parameter: Any?) -> Any? {
        guard searchNames.contains(attribute) else { return nil }
        guard let q = parameter as? [String: Any] else { axlog("search with \(String(describing: parameter))"); return nil }
        let keys = (q["AXSearchKey"] as? [String]) ?? (q["AXSearchKey"] as? String).map { [$0] } ?? []
        let back = (q["AXDirection"] as? String) == "AXDirectionPrevious"
        let limit = (q["AXResultsLimit"] as? Int) ?? 1
        let start = (q["AXStartElement"] as? ItemElement)?.index
        axlog("search \(attribute.rawValue) \(keys) back \(back) limit \(limit) start \(String(describing: q["AXStartElement"])) \(start ?? -9) all \(q.keys.sorted())")
        let hit: (Int) -> Bool = { i in
            keys.contains { key in
                if key == "AXAnyTypeSearchKey" { return true }
                if key == "AXTableSearchKey" { return self.items[i].startsTable }
                if key == "AXHeadingSearchKey" { return self.items[i].isHeading }
                return false
            }
        }
        var found: [ItemElement] = []
        var i = start.map { $0 + (back ? -1 : 1) } ?? (back ? items.count - 1 : 0)
        while items.indices.contains(i), limit < 0 || found.count < limit { if hit(i) { found.append(elements[i]) }; i += back ? -1 : 1 }
        return attribute.rawValue == "AXUIElementCountForSearchPredicate" ? found.count as Any : found as Any
    }

    fileprivate func item(_ index: Int) -> (spoken: String, level: Int?) {
        if case .heading(let level) = items[index].kind { return (items[index].spoken, level) }
        return (items[index].spoken, nil)
    }
    fileprivate func isCurrent(_ index: Int) -> Bool { index == current && window?.firstResponder === self }
}

/// What VoiceOver sees for one item.
final class ItemElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    private weak var list: ItemListView?
    let index: Int

    init(list: ItemListView, index: Int) {
        self.list = list
        self.index = index
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityParent() -> Any? { list }
    // Not optional, because NSAccessibilityElementProtocol says so.
    override func accessibilityIdentifier() -> String { "item \(index)" }
    override func accessibilityWindow() -> Any? { list?.window }
    override func accessibilityTopLevelUIElement() -> Any? { list?.window }
    override func accessibilityFrame() -> NSRect { list?.screenFrame(of: index) ?? .zero }
    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] {
        super.accessibilityParameterizedAttributeNames() + (list?.searchNames ?? [])
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        list?.search(attribute, parameter) ?? super.accessibilityAttributeValue(attribute, forParameter: parameter)
    }
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityRole() -> NSAccessibility.Role? {
        if list?.isTableStart(index) == true { return .table }
        axlog("role \(index)")
        return list?.item(index).level == nil ? .staticText : NSAccessibility.Role(rawValue: "AXHeading")
    }
    override func accessibilityLabel() -> String? {
        guard let item = list?.item(index), item.level != nil || list?.isTableStart(index) == true else { return nil }
        return item.spoken
    }
    override func accessibilityValue() -> Any? {
        guard let item = list?.item(index) else { return nil }
        if let level = item.level { return NSNumber(value: level) }
        return item.spoken
    }
    override func isAccessibilityFocused() -> Bool { list?.isCurrent(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused, let list, !list.isCurrent(index) else { return }
        list.window?.makeFirstResponder(list)
        list.move(to: index)
    }
    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] { list?.accessibilityCustomRotors() ?? [] }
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

/// VoiceOver's Headings or Tables rotor, and its next and previous commands.
final class ItemRotorSource: NSObject, NSAccessibilityCustomRotorItemSearchDelegate {
    let type: NSAccessibilityCustomRotor.RotorType
    private let stops: [Int]
    private weak var list: ItemListView?

    init(type: NSAccessibilityCustomRotor.RotorType, stops: [Int], list: ItemListView) {
        self.type = type
        self.stops = stops
        self.list = list
    }

    func rotor(_ rotor: NSAccessibilityCustomRotor,
               resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let list else { return nil }
        axlog("rotor \(type.rawValue) \(searchParameters.searchDirection.rawValue) from \(String(describing: (searchParameters.currentItem?.targetElement as? ItemElement)?.index)) current \(searchParameters.currentItem != nil) filter \(searchParameters.filterString)")
        let forward = searchParameters.searchDirection == .next
        let from = (searchParameters.currentItem?.targetElement as? ItemElement)?.index
            ?? (searchParameters.currentItem == nil ? (forward ? -1 : Int.max) : list.current)
        let filter = searchParameters.filterString.lowercased()
        let candidates = filter.isEmpty ? stops : stops.filter { list.item($0).spoken.lowercased().contains(filter) }
        guard let stop = forward ? candidates.first(where: { $0 > from }) : candidates.last(where: { $0 < from }) else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: list.element(at: stop))
        let item = list.item(stop)
        result.customLabel = item.level.map { "\(item.spoken), level \($0)" } ?? "Table. " + item.spoken
        return result
    }
}
#endif
