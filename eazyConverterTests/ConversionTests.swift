import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import eazyConverter

/// Runs on Mac, iPhone and iPad, because the readers and writers use different
/// system classes on each.
final class ConversionTests: XCTestCase {
    private let sample = """
    # Garden plan

    Plant the beans in spring.

    ## Tools

    - Spade
    - Watering can

    1. Dig
    2. Water

    | Plant | Month |
    | --- | --- |
    | Beans | April |
    | Kale | June |
    """

    private func document() -> DocumentModel {
        var doc = MarkdownReader.read(text: sample, fileName: "plan.md")
        doc.language = "en"
        return doc
    }

    private func reopen(_ format: ExportFormat) throws -> DocumentModel {
        let data = try format.data(for: document())
        XCTAssertFalse(data.isEmpty)
        return try Importer.parse(data, fileName: "plan.\(format.fileExtension)",
                                  type: UTType(filenameExtension: format.fileExtension))
    }

    private func assertStructure(_ doc: DocumentModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(doc.headings.map(\.text), ["Garden plan", "Tools"], file: file, line: line)
        XCTAssertEqual(doc.headings.map(\.headingLevel), [1, 2], file: file, line: line)
        let items = doc.blocks.filter { if case .listItem = $0.kind { return true } else { return false } }
        XCTAssertEqual(items.map(\.text), ["Spade", "Watering can", "Dig", "Water"], file: file, line: line)
        let tables = doc.blocks.compactMap { block -> [[String]]? in
            if case .table(let rows, _) = block.kind { return rows } else { return nil }
        }
        XCTAssertEqual(tables, [[["Plant", "Month"], ["Beans", "April"], ["Kale", "June"]]], file: file, line: line)
    }

    func testWordKeepsStructure() throws { assertStructure(try reopen(.docx)) }
    func testHTMLKeepsStructure() throws { assertStructure(try reopen(.html)) }
    func testMarkdownKeepsStructure() throws { assertStructure(try reopen(.md)) }

    func testPlainTextKeepsWords() throws {
        XCTAssertTrue(try reopen(.txt).plainText.contains("Plant the beans in spring."))
    }

    func testPDFKeepsHeadingsAndText() throws {
        let doc = try reopen(.pdf)
        XCTAssertTrue(doc.headings.map(\.text).contains("Garden plan"), "\(doc.headings.map(\.text))")
        XCTAssertTrue(doc.plainText.contains("Plant the beans in spring."))
    }

    /// Word's own "List Bullet" and "List Number" styles make a list without marking each paragraph.
    func testWordListStylesAreLists() throws {
        func style(_ id: String, _ name: String, _ inside: String) -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/>\(inside)</w:style>"
        }
        func list(_ id: Int) -> String { "<w:pPr><w:numPr><w:numId w:val=\"\(id)\"/></w:numPr></w:pPr>" }
        func paragraph(_ style: String, _ text: String, _ extra: String = "") -> String {
            "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/>\(extra)</w:pPr><w:r><w:t>\(text)</w:t></w:r></w:p>"
        }
        func format(_ id: Int, _ kind: String) -> String {
            "<w:abstractNum w:abstractNumId=\"\(id)\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"\(kind)\"/></w:lvl></w:abstractNum>"
        }
        var zip = ZipWriter()
        zip.add("word/styles.xml", "<w:styles xmlns:w=\"w\">" + style("LB", "List Bullet", list(1)) + style("LB2", "List Bullet 2", list(1))
            + style("LN", "List Number", list(2)) + style("Mine", "My steps", "<w:basedOn w:val=\"LN\"/>") + "</w:styles>")
        zip.add("word/numbering.xml", "<w:numbering xmlns:w=\"w\">" + format(0, "bullet") + format(1, "decimal")
            + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num><w:num w:numId=\"2\"><w:abstractNumId w:val=\"1\"/></w:num></w:numbering>")
        zip.add("word/document.xml", "<w:document xmlns:w=\"w\"><w:body>" + paragraph("LN", "Dig") + paragraph("Mine", "Water")
            + paragraph("LB", "Spade") + paragraph("LB2", "Small spade")
            + paragraph("LB", "Not a list", "<w:numPr><w:numId w:val=\"0\"/></w:numPr>") + "</w:body></w:document>")
        let doc = try Importer.parse(zip.finish(), fileName: "lists.docx", type: .docx)
        XCTAssertEqual(doc.blocks.map(\.kind), [
            .listItem(ordered: true, number: 1, depth: 0), .listItem(ordered: true, number: 2, depth: 0),
            .listItem(ordered: false, number: 1, depth: 0), .listItem(ordered: false, number: 2, depth: 1), .paragraph
        ])
    }

    /// Many programs put a paragraph inside each list item, and every web page starts with a doctype.
    func testWebPageListsWithParagraphs() {
        let html = "<!DOCTYPE html>\n<html><body><h1>Plan</h1><ol>\n<li><p>Dig</p></li>\n<li><p>Water</p><p>Twice a week.</p></li></ol><p>Done.</p></body></html>"
        let doc = HTMLReader.read(html: html, fileName: "plan.html")
        XCTAssertEqual(doc.blocks.map(\.text), ["Plan", "Dig", "Water", "Twice a week.", "Done."])
        XCTAssertEqual(doc.blocks.map(\.kind), [
            .heading(level: 1), .listItem(ordered: true, number: 1, depth: 0), .listItem(ordered: true, number: 2, depth: 0), .paragraph, .paragraph
        ])
    }

    /// Lines of the same size measure a little differently in a picture, and mustn't become headings.
    func testOrdinaryLinesInAPictureAreNotHeadings() throws {
        let text = "Plant the beans in spring\nas soon as we can\nMonday\nAsk a volunteer (Jo) by phone\non average, sow more"
        let picture = try XCTUnwrap(TextImageRenderer.image(text: text, fontSize: 40, theme: .blackOnWhite))
        XCTAssertEqual(try OCR.blocks(in: picture).filter(\.isHeading).map(\.text), [])
    }

    func testBigLinesInAPictureAreStillHeadings() {
        let lines: [(text: String, height: CGFloat)] = [("Garden plan", 0.04), ("Plant the beans in spring, before", 0.02), ("as soon as we can", 0.012)]
        let body = OCR.bodyHeight(lines)
        XCTAssertEqual(lines.map { OCR.relativeSize($0.height, body: body) }, [24, 12, 12])
    }

    /// PDFs saved from Word draw bullets with a symbol font, which come out as private characters.
    func testSymbolFontBulletsAreListItems() {
        let blocks = StructureGuesser.blocks(from: [StyledLine(text: "\u{F0B7} Spade", size: 12), StyledLine(text: "\u{F0B7}Kale", size: 12)])
        XCTAssertEqual(blocks.map(\.text), ["Spade", "Kale"])
        XCTAssertTrue(blocks.allSatisfy { if case .listItem = $0.kind { return true } else { return false } })
    }

    func testRTFOpens() throws {
        let rtf = #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs40\b Garden plan\b0\par\fs24 Plant the beans in spring, before the last frost of the year has passed.\par}"#
        let doc = try Importer.parse(Data(rtf.utf8), fileName: "plan.rtf", type: .rtf)
        XCTAssertEqual(doc.headings.first?.text, "Garden plan")
    }

    func testFileOpensFromDisk() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan.md")
        try Data(sample.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        assertStructure(try await Importer.load(from: url))
    }

    /// Phone photos are stored sideways with a "turn me" flag.
    func testSidewaysPhotoIsTurnedUpright() async throws {
        let upright = try XCTUnwrap(TextImageRenderer.image(text: "Plant the beans in spring\nWater the kale in June",
                                                            fontSize: 64, theme: .blackOnWhite, width: 1200))
        let turned = CIImage(cgImage: upright).oriented(.left)
        let stored = try XCTUnwrap(CIContext().createCGImage(turned, from: turned.extent))
        XCTAssertEqual(stored.width, upright.height)

        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, stored, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let opened = try OCR.cgImage(from: data as Data)
        XCTAssertEqual(opened.width, upright.width)
        XCTAssertEqual(opened.height, upright.height)

        let doc = try await Importer.load(photo: data as Data)
        XCTAssertEqual(doc.blocks.first?.text, "Image description")
        XCTAssertTrue(doc.plainText.localizedCaseInsensitiveContains("beans in spring"), doc.plainText)
        print("PHOTO DESCRIPTION: \(doc.blocks[1].text)")
    }

    /// VoiceOver's own heading and table commands use rotors of the system types.
    /// Under names of our own, VoiceOver says "Heading not found".
    @MainActor
    func testVoiceOverCanJumpToHeadingsAndTables() throws {
        let reading = ReadingText(document())
        let view = ReadingTextView(reading: reading, caret: .constant(0), jump: .constant(nil))
        let coordinator = view.makeCoordinator()
        let text = reading.text.string as NSString
        #if os(iOS)
        let tv = UITextView()
        coordinator.load(reading, into: tv)
        let rotors = try XCTUnwrap(tv.accessibilityCustomRotors)
        XCTAssertEqual(rotors.map(\.systemRotorType), [.heading, .table])
        func stops(_ rotor: UIAccessibilityCustomRotor) -> [String] {
            var found: [String] = []
            let search = UIAccessibilityCustomRotorSearchPredicate()
            search.searchDirection = .next
            search.currentItem = UIAccessibilityCustomRotorItemResult(targetElement: tv, targetRange: nil)
            while let item = rotor.itemSearchBlock(search), let range = item.targetRange, found.count < 9 {
                found.append(tv.text(in: range) ?? "")
                search.currentItem = item
            }
            return found
        }
        #else
        let tv = NSTextView()
        coordinator.load(reading, into: tv)
        let rotors = tv.accessibilityCustomRotors()
        XCTAssertEqual(rotors.map(\.type), [.heading, .table])
        func stops(_ rotor: NSAccessibilityCustomRotor) -> [String] {
            var found: [String] = []
            let search = NSAccessibilityCustomRotor.SearchParameters()
            search.searchDirection = .next
            while let item = rotor.itemSearchDelegate?.rotor(rotor, resultFor: search), found.count < 9 {
                found.append(text.substring(with: item.targetRange))
                search.currentItem = item
            }
            return found
        }
        #endif
        XCTAssertEqual(stops(rotors[0]), ["Garden plan", "Tools"])
        XCTAssertEqual(stops(rotors[1]).count, 1)
        XCTAssertGreaterThan(text.length, 0)
    }

    #if os(macOS)
    /// The one-item view gives VoiceOver every item, with heading and table stops, forwards and back.
    @MainActor
    func testOneItemViewStopsAtHeadingsAndTables() throws {
        let list = ItemListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        list.load(document())
        let elements = try XCTUnwrap(list.accessibilityChildren() as? [ItemElement])
        XCTAssertEqual(elements.first?.accessibilityLabel(), "Garden plan")
        XCTAssertEqual(elements[1].accessibilityValue() as? String, "Plant the beans in spring.")
        /// Asks what VoiceOver asks when you press its next or previous command.
        func stop(_ key: String, from element: ItemElement, back: Bool = false) -> Int? {
            let question: [String: Any] = ["AXSearchKey": key, "AXDirection": back ? "AXDirectionPrevious" : "AXDirectionNext",
                                           "AXResultsLimit": 1, "AXStartElement": element]
            let answer = list.accessibilityAttributeValue(.init(rawValue: "AXUIElementsForSearchPredicate"), forParameter: question)
            return (answer as? [ItemElement])?.first?.index
        }
        let last = try XCTUnwrap(elements.last)
        XCTAssertEqual(stop("AXHeadingSearchKey", from: elements[1]), 2)
        XCTAssertEqual(stop("AXHeadingSearchKey", from: elements[1], back: true), 0)
        XCTAssertNil(stop("AXHeadingSearchKey", from: last))
        XCTAssertNil(stop("AXHeadingLevel6SearchKey", from: elements[1]))
        let table = try XCTUnwrap(stop("AXTableSearchKey", from: elements[1]))
        XCTAssertEqual(elements[table].accessibilityRole(), .table)
        XCTAssertEqual(elements[table].accessibilityLabel(), "Column headers: Plant, Month")
        XCTAssertEqual(elements[table + 1].accessibilityValue() as? String, "Row 1 of 2. Plant: Beans, Month: April")
        XCTAssertEqual(stop("AXTableSearchKey", from: last, back: true), table)
    }

    /// Switching views while reading aloud asks for an item before the list has a size.
    @MainActor
    func testOneItemViewWithNoSizeYet() {
        let list = ItemListView(frame: .zero)
        list.load(document())
        list.beingRead = 1
        XCTAssertNotNil(list.accessibilityVisibleChildren())
        list.setFrameSize(NSSize(width: 500, height: 300))
        XCTAssertGreaterThan(list.frame.height, 50)
    }

    /// A book-length document must open in the one-item view without a wait.
    @MainActor
    func testOneItemViewIsQuickWithALongDocument() throws {
        let blocks = (1...10_000).map { Block(kind: $0 % 10 == 1 ? .heading(level: 2) : .paragraph, text: "Paragraph \($0) has a sentence or two in it, like most do in a book.") }
        let list = ItemListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let start = Date()
        list.load(DocumentModel(title: "Book", sourceFileName: "book.txt", blocks: blocks))
        let seconds = Date().timeIntervalSince(start)
        print("LONG DOCUMENT: \(seconds) seconds")
        // VoiceOver only gets the items nearby, and searches for the rest.
        XCTAssertLessThan(list.accessibilityChildren()?.count ?? .max, 500)
        let question: [String: Any] = ["AXSearchKey": "AXHeadingSearchKey", "AXDirection": "AXDirectionPrevious", "AXResultsLimit": 1]
        let answer = list.accessibilityAttributeValue(.init(rawValue: "AXUIElementsForSearchPredicate"), forParameter: question)
        let heading = try XCTUnwrap((answer as? [ItemElement])?.first)
        XCTAssertEqual(heading.accessibilityLabel(), blocks[9_990].text)
        XCTAssertTrue((list.accessibilityChildren() as? [ItemElement])?.contains { $0 === heading } ?? false)
        XCTAssertNotEqual(list.accessibilityIndex(ofChild: heading), NSNotFound)
        XCTAssertLessThan(seconds, 5)
    }
    #endif

    #if os(iOS)
    /// Headings must keep growing with the person's text size.
    @MainActor
    func testHeadingsFollowTextSize() throws {
        let reading = ReadingText(document())
        let font = try XCTUnwrap(reading.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))

        let tv = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        tv.adjustsFontForContentSizeCategory = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.addSubview(tv)
        window.isHidden = false
        tv.attributedText = reading.text

        func headingSize(_ category: UIContentSizeCategory) -> CGFloat {
            window.traitOverrides.preferredContentSizeCategory = category
            window.updateTraitsIfNeeded()
            window.layoutIfNeeded()
            return (tv.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        }
        let normal = headingSize(.large)
        let largest = headingSize(.accessibilityExtraExtraExtraLarge)
        print("HEADING SIZES: \(normal) then \(largest)")
        XCTAssertGreaterThan(largest, normal * 1.3)
    }
    #endif
}
