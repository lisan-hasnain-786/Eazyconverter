import Foundation
import CoreGraphics
import UniformTypeIdentifiers

// The part of the extension that opens and writes documents. It's compiled together
// with eazyConverter's own readers and writers, so a file converts the same way here
// as in the app.
//
// It takes a document's bytes on standard input and gives the answer on standard output.
// It never sees a path, and it shuts itself off from the network and from the person's
// files before it reads anything. Each document gets a new process, so a damaged file
// can't harm the next one.
//
//   eazyconverter-helper read <file name>
//   eazyconverter-helper convert <file name> <docx|pdf|html|txt|md>
//   eazyconverter-helper selfcheck
//
// The answer is one line of JSON. After "convert", the new file's bytes follow it.

// Declared here because Swift hides it: Apple marks it deprecated, but still ships it.
@_silgen_name("sandbox_init")
private func sandboxInit(_ profile: UnsafePointer<CChar>, _ flags: UInt64,
                         _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

/// Vision keeps its own working files under /private/var/folders, so that stays writable.
private let lockdown = """
(version 1)
(allow default)
(deny network*)
(deny file-read-data (subpath "/Users") (subpath "/Volumes"))
(deny file-write*)
(allow file-write* (subpath "/private/var/folders") (literal "/dev/null"))
"""

private struct Failure: Error, LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// MARK: Answers

/// How much structure a document has. Counts and levels only, never its words.
private struct Structure: Encodable {
    var headingLevels: [Int] = []
    var tables = 0
    var tablesWithoutHeaders = 0
    var listItems = 0

    init() {}

    init(_ doc: DocumentModel) {
        for block in doc.blocks {
            switch block.kind {
            case .heading(let level): headingLevels.append(level)
            case .table(_, let hasHeader):
                tables += 1
                if !hasHeader { tablesWithoutHeaders += 1 }
            case .listItem: listItems += 1
            default: break
            }
        }
    }
}

private struct Heading: Encodable {
    let level: Int
    let text: String
}

private struct ReadAnswer: Encodable {
    let title: String
    let language: String
    let words: Int
    let headings: [Heading]
    let structure: Structure
    let picturesLeftOut: Int
    let notes: [String]
    let markdown: String
}

private struct ConvertAnswer: Encodable {
    let words: Int
    let language: String
    let source: Structure
    /// What was found when the finished file was opened again.
    let saved: Structure
    let picturesLeftOut: Int
    let notes: [String]
    /// Anything the finished file lost, in plain words. Empty means nothing was lost.
    let losses: [String]
}

private struct ErrorAnswer: Encodable { let error: String }

// MARK: Work

private func open(_ data: Data, name: String) throws -> DocumentModel {
    if data.isEmpty { throw Failure("This file is empty.") }
    let type = UTType(filenameExtension: (name as NSString).pathExtension.lowercased())
    var doc = try Importer.parse(data, fileName: name, type: type)
    let text = doc.plainText
    // A blank PDF still has page markers, so look for words rather than blocks.
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ImportError.noText }
    doc.language = Language.detect(text)
    return doc
}

private func picturesLeftOut(_ data: Data, name: String) -> Int {
    guard name.lowercased().hasSuffix(".docx"), let zip = try? ZipReader(data: data) else { return 0 }
    return zip.entries.keys.filter { $0.hasPrefix("word/media/") }.count
}

private func convert(_ data: Data, name: String, to format: ExportFormat) throws -> (ConvertAnswer, Data) {
    let doc = try open(data, name: name)
    let out = try format.data(for: doc)
    if out.isEmpty { throw Failure("The new file came out empty, so nothing was saved.") }

    let before = Structure(doc)
    var after = Structure()
    var losses: [String] = []
    switch format {
    case .docx, .html, .md:
        // Open the finished file again and compare it with what went in.
        let again = try Importer.parse(out, fileName: "check.\(format.fileExtension)", type: format.contentType)
        after = Structure(again)
        if pieces(doc, headings: true) != pieces(again, headings: true) { losses.append("some headings changed") }
        if pieces(doc, headings: false) != pieces(again, headings: false) { losses.append("some list items changed") }
        if tables(doc) != tables(again) { losses.append("some tables changed") }
        if after.tablesWithoutHeaders > before.tablesWithoutHeaders { losses.append("a table lost its header row") }
    case .pdf:
        // Reopening a PDF only guesses its structure, so read the tags themselves.
        guard let tags = PDFTags(out), tags.isTagged else {
            losses.append("the PDF has no tags")
            break
        }
        after = tags.structure
        if after.headingLevels != before.headingLevels { losses.append("some headings aren't tagged") }
        if after.listItems < before.listItems { losses.append("some list items aren't tagged") }
        if after.tables < before.tables { losses.append("some tables aren't tagged") }
        if tags.tablesWithHeaderCells < before.tables - before.tablesWithoutHeaders {
            losses.append("a table lost its header cells")
        }
    case .txt:
        break
    }
    return (ConvertAnswer(words: doc.wordCount, language: doc.language, source: before, saved: after,
                          picturesLeftOut: picturesLeftOut(data, name: name),
                          notes: doc.notes, losses: losses), out)
}

/// Headings with their level, or list items with their kind and depth, for comparing two documents.
private func pieces(_ doc: DocumentModel, headings: Bool) -> [String] {
    doc.blocks.compactMap { block in
        switch block.kind {
        case .heading(let level) where headings: return "\(level) \(block.text.collapsedWhitespace)"
        case .listItem(let ordered, _, let depth) where !headings:
            return "\(ordered) \(depth) \(block.text.collapsedWhitespace)"
        default: return nil
        }
    }
}

private func tables(_ doc: DocumentModel) -> [[[String]]] {
    doc.blocks.compactMap { block in
        guard case .table(let rows, _) = block.kind else { return nil }
        return rows.map { $0.map(\.collapsedWhitespace) }
    }
}

// MARK: PDF tags

/// Counts the structure tags stored in a PDF, which are what a screen reader uses.
private struct PDFTags {
    private(set) var isTagged = false
    private(set) var structure = Structure()
    private(set) var tablesWithHeaderCells = 0

    init?(_ data: Data) {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider),
              let catalog = pdf.catalog else { return nil }
        var mark: CGPDFDictionaryRef?
        var marked: CGPDFBoolean = 0
        if CGPDFDictionaryGetDictionary(catalog, "MarkInfo", &mark), let mark {
            CGPDFDictionaryGetBoolean(mark, "Marked", &marked)
        }
        var root: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "StructTreeRoot", &root), let root else { return }
        isTagged = marked != 0
        _ = walk(root, depth: 0)
    }

    /// Visits an element and everything inside it. Returns whether it holds a header cell.
    private mutating func walk(_ element: CGPDFDictionaryRef, depth: Int) -> Bool {
        guard depth < 60 else { return false }
        var raw: UnsafePointer<CChar>?
        let kind = CGPDFDictionaryGetName(element, "S", &raw) ? raw.map { String(cString: $0) } ?? "" : ""
        if kind.count == 2, kind.first == "H", let level = Int(kind.dropFirst()) { structure.headingLevels.append(level) }
        if kind == "LI" { structure.listItems += 1 }
        if kind == "Table" { structure.tables += 1 }
        var hasHeader = kind == "TH"

        var child: CGPDFDictionaryRef?
        var children: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(element, "K", &children), let children {
            for i in 0..<CGPDFArrayGetCount(children) {
                var item: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(children, i, &item), let item, walk(item, depth: depth + 1) { hasHeader = true }
            }
        } else if CGPDFDictionaryGetDictionary(element, "K", &child), let child, walk(child, depth: depth + 1) {
            hasHeader = true
        }
        if kind == "Table", hasHeader { tablesWithHeaderCells += 1 }
        return hasHeader
    }
}

// MARK: Self check

/// Tries what the lockdown should stop. Nothing listens on this port, and nothing is sent.
private func selfCheck() -> [String: Bool] {
    let sock = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(9).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    let networkBlocked = sock < 0 || (connected != 0 && errno == EPERM)
    if sock >= 0 { close(sock) }

    let home = NSHomeDirectory()
    let listed = (try? FileManager.default.contentsOfDirectory(atPath: home)) != nil
    let written = FileManager.default.createFile(atPath: home + "/.eazyconverter-selfcheck", contents: Data())
    if written { try? FileManager.default.removeItem(atPath: home + "/.eazyconverter-selfcheck") }
    return ["networkBlocked": networkBlocked, "readingFilesBlocked": !listed, "writingFilesBlocked": !written]
}

// MARK: Start

// Keep the real output to ourselves: anything a system framework prints goes to the error stream.
private let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO))
dup2(STDERR_FILENO, STDOUT_FILENO)

private func answer<T: Encodable>(_ value: T, then data: Data = Data(), status: Int32 = 0) -> Never {
    let json = (try? JSONEncoder().encode(value)) ?? Data(#"{"error":"The converter couldn't write its answer."}"#.utf8)
    try? output.write(contentsOf: json + Data("\n".utf8) + data)
    exit(status)
}

private var problem: UnsafeMutablePointer<CChar>?
guard sandboxInit(lockdown, 0, &problem) == 0 else {
    answer(ErrorAnswer(error: "The converter couldn't lock itself away from your files and the internet, so it stopped."), status: 1)
}

private let arguments = CommandLine.arguments
do {
    switch (arguments.dropFirst().first, arguments.count) {
    case ("selfcheck", 2):
        answer(selfCheck())
    case ("read", 3):
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let doc = try open(data, name: arguments[2])
        answer(ReadAnswer(
            title: doc.title, language: doc.language, words: doc.wordCount,
            headings: doc.headings.map { Heading(level: $0.headingLevel ?? 1, text: $0.text) },
            structure: Structure(doc), picturesLeftOut: picturesLeftOut(data, name: arguments[2]),
            notes: doc.notes, markdown: TextExporter.markdown(doc)))
    case ("convert", 4):
        guard let format = ExportFormat(rawValue: arguments[3]) else { throw Failure("Unknown format.") }
        let (result, file) = try convert(FileHandle.standardInput.readDataToEndOfFile(), name: arguments[2], to: format)
        answer(result, then: file)
    default:
        throw Failure("Usage: read <file name>, convert <file name> <format>, or selfcheck.")
    }
} catch {
    answer(ErrorAnswer(error: error.localizedDescription), status: 1)
}
