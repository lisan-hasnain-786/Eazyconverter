import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#else
import AppKit
#endif

struct ContentView: View {
    @StateObject private var store = DocumentStore()
    @StateObject private var reader = SpeechReader()
    @Environment(\.scenePhase) private var scenePhase

    @State private var showImporter = false
    @State private var showPasteSheet = false
    @State private var showImageSheet = false
    @State private var showConvert = false
    /// Chosen in the convert sheet, and run once that sheet has closed.
    @State private var afterConvertSheet: (() -> Void)?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var showPhotos = false
    @State private var pickedPhoto: PhotosPickerItem?
    #endif

    @State private var exportFile: ExportFile?
    @State private var exportType: UTType = .data
    /// The upload screen is showing because a document was closed, not because the app just opened.
    @State private var cameBack = false
    @State private var exportName = ""
    @State private var showExporter = false
    @State private var isExporting = false

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoading {
                    ProgressView("Opening and reading the file…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let doc = store.document {
                    DocumentView(doc: doc, reader: reader, onConvert: { showConvert = true })
                } else {
                    WelcomeView(
                        cameBack: cameBack,
                        open: { showImporter = true },
                        photo: choosePhoto,
                        paste: { showPasteSheet = true }
                    )
                }
            }
            .navigationTitle(store.document?.title ?? "eazyConverter")
            #if os(iOS)
            // A small title leaves the screen to the document.
            .navigationBarTitleDisplayMode(store.document == nil ? .automatic : .inline)
            #endif
            .toolbar { toolbarContent }
        }
        #if os(iOS)
        // The system's own picker: the app sees only the photo chosen, and needs no
        // permission to the photo library.
        .photosPicker(isPresented: $showPhotos, selection: $pickedPhoto, matching: .images,
                      preferredItemEncoding: .current)
        .onChange(of: pickedPhoto) { _, photo in
            guard let photo else { return }
            pickedPhoto = nil
            Task { await store.openPhoto { try await photo.loadTransferable(type: Data.self) } }
        }
        #endif
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Importer.openableTypes) { result in
            switch result {
            case .success(let url):
                Task { await store.open(url) }
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $showExporter, document: exportFile, contentType: exportType,
                      defaultFilename: exportName) { result in
            switch result {
            case .success(let url): announceAfterClosing("Saved \(url.lastPathComponent)")
            case .failure(let error): store.errorMessage = error.localizedDescription
            }
            exportFile = nil   // drop the exported bytes from memory
        }
        .sheet(isPresented: $showPasteSheet) {
            PasteTextSheet { text, title in store.openText(text, title: title) }
        }
        .sheet(isPresented: $showConvert, onDismiss: {
            afterConvertSheet?()
            afterConvertSheet = nil
        }) {
            ConvertSheet(
                save: { format in afterConvertSheet = { export(format) } },
                savePicture: { afterConvertSheet = { showImageSheet = true } }
            )
        }
        .sheet(isPresented: $showImageSheet) {
            TextToImageSheet(initialText: store.document?.plainText ?? "",
                             title: store.document?.title ?? "Text image")
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { store.errorMessage != nil },
                                    set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: store.document) { old, newDoc in
            reader.load(newDoc)
            if old != nil, newDoc == nil { cameBack = true }
        }
        #if DEBUG
        .task {
            // For the automated tests, which can't easily work the file picker.
            if ProcessInfo.processInfo.arguments.contains("-openSampleDocument") {
                let big = UserDefaults.standard.integer(forKey: "bigSample")
                if big > 0 {
                    let text = (1...big).map { "## Part \($0)\n\nThis is paragraph number \($0) of a long document. It has a couple of sentences, like most do.\n\n- One point" }.joined(separator: "\n\n")
                    store.openText(text, title: "Long")
                    return
                }
                store.openText("# Garden plan\n\nPlant the beans.\n\nWater them every morning before the sun is high, and again in the evening if the soil feels dry. Tie the stems to a cane once they reach your knee, and pick the pods while they are still young and tender.\n\n## Tools\n\n- Spade\n- Can\n\n## Planting table\n\n| Plant | Month |\n| --- | --- |\n| Beans | May |\n| Peas | March |\n\n## Notes\n\nWater often.", title: "Garden plan")
            }
        }
        #endif
        #if os(iOS)
        // Hide the document from the app switcher snapshot.
        .overlay {
            if scenePhase != .active { PrivacyCover() }
        }
        #endif
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if store.document != nil {
                Button(action: backToUpload) {
                    Label("Back to upload screen", systemImage: "chevron.backward")
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !uploadInMoreMenu { uploadButton }

            if store.document != nil {
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button("Save as \(format.title)…") { export(format) }
                    }
                    Divider()
                    Button("Save as picture (PNG)…") { showImageSheet = true }
                } label: {
                    ToolbarMenuLabel(name: "Convert and save", symbol: "square.and.arrow.down")
                }
                .accessibilityLabel("Convert and save")
                .disabled(isExporting)
            }
        }
        ToolbarItemGroup(placement: .secondaryAction) {
            if uploadInMoreMenu { uploadButton }
            #if os(iOS)
            Button(action: choosePhoto) {
                Label("Choose a photo", systemImage: "photo.on.rectangle")
            }
            #endif
            Button {
                showPasteSheet = true
            } label: {
                Label("Type or paste text", systemImage: "doc.text")
            }
            Button {
                showImageSheet = true
            } label: {
                Label("Make picture from text", systemImage: "photo")
            }
            if store.document != nil {
                Button {
                    if let text = store.document?.plainText {
                        Pasteboard.copy(text)
                        announce("All text copied")
                    }
                } label: {
                    Label("Copy all text", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    reader.stop()
                    store.clear()
                } label: {
                    Label("Clear document", systemImage: "xmark.circle")
                }
            }
        }
    }

    private var uploadButton: some View {
        Button {
            showImporter = true
        } label: {
            Label("Upload file to convert", systemImage: "square.and.arrow.up")
        }
        .keyboardShortcut("o", modifiers: .command)
    }

    /// On a narrow screen, an open document needs the room for its title.
    private var uploadInMoreMenu: Bool {
        #if os(iOS)
        return widthClass == .compact && store.document != nil
        #else
        return false
        #endif
    }

    /// On iPhone and iPad, photos live in the photo library, which the file picker can't open.
    private func choosePhoto() {
        #if os(iOS)
        showPhotos = true
        #endif
    }

    /// Leaves the document and erases it from memory.
    private func backToUpload() {
        reader.stop()
        store.clear()
    }

    private func export(_ format: ExportFormat) {
        guard let doc = store.document else { return }
        isExporting = true
        announce("Preparing \(format.title)")
        Task {
            defer { isExporting = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) { try format.data(for: doc) }.value
                exportFile = ExportFile(data: data)
                exportType = format.contentType
                exportName = safeFileName(doc.title)
                showExporter = true
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }
}

func safeFileName(_ title: String) -> String {
    let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
    let cleaned = title.components(separatedBy: bad).joined(separator: " ").collapsedWhitespace
    return cleaned.isEmpty ? "Document" : String(cleaned.prefix(80))
}

/// On Mac, a toolbar menu takes its spoken name from its symbol, so VoiceOver would hear
/// "Download" or "Volume High". This gives the symbol the menu's own name instead.
struct ToolbarMenuLabel: View {
    let name: String
    let symbol: String

    var body: some View {
        Label {
            Text(name)
        } icon: {
            #if os(macOS)
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name) {
                Image(nsImage: image)
            }
            #else
            Image(systemName: symbol)
            #endif
        }
    }
}

private struct WelcomeView: View {
    let cameBack: Bool
    let open: () -> Void
    let photo: () -> Void
    let paste: () -> Void

    static let privacyPolicy = URL(string: "https://github.com/lisan-hasnain-786/Eazyconverter/blob/main/PRIVACY.md")!

    #if os(iOS)
    static let steps = [
        "Choose Upload file to convert and pick a PDF, Word document, web page or text file. For a picture in your photo library, choose Choose a photo. A picture gets a description of what it shows, plus any text in it.",
        "Read it with VoiceOver: set the rotor to Lines, Words or Characters, then swipe up or down. Set the rotor to Headings to jump between headings. With a keyboard, use the arrow keys.",
        "To hear it read aloud, choose Read aloud and navigate, then Read aloud. With a keyboard, press Command-Shift-R. Press it again to pause.",
        "To convert, choose Convert and save, then pick Word, PDF, web page, plain text or Markdown.",
        "When you're done, choose Back to upload screen. Nothing is kept after that."
    ]
    #else
    static let steps = [
        "Choose Upload file to convert, or press Command-O, and pick a PDF, Word document, web page, text file or picture. A picture gets a description of what it shows, plus any text in it.",
        "Read it with the arrow keys. Up and Down move by line. Use the VoiceOver rotor, or Command-Shift-H, to jump to a heading.",
        "To hear it read aloud, press Command-Shift-R. Press it again to pause.",
        "To convert, choose Convert and save, or press Command-Shift-S, then pick Word, PDF, web page, plain text or Markdown.",
        "When you're done, choose Clear document. Nothing is kept after that."
    ]
    #endif

    @FocusState private var keyboardOnUpload: Bool
    @AccessibilityFocusState private var voiceOverOnUpload: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("How to use eazyConverter")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHeading(.h2)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 12) {
                    Button(action: open) {
                        Label("Upload file to convert", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .focused($keyboardOnUpload)
                    .accessibilityFocused($voiceOverOnUpload)
                    #if os(iOS)
                    Button(action: photo) {
                        Label("Choose a photo", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    #endif
                    Button(action: paste) {
                        Label("Type or paste text", systemImage: "doc.text")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Text("Opens")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHeading(.h2)
                Text("PDF, Word (.docx), web pages (.html), plain text, Markdown, RTF, and pictures such as photos and screenshots. Pictures get a description of what they likely show, plus any text in them. Text in scanned PDFs is read too. All of this happens on your device.")

                Text("Saves as")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHeading(.h2)
                Text("Word, PDF, web page, plain text, Markdown, and PNG picture.")

                Text("Privacy")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHeading(.h2)
                Text("Everything happens on this device. The app has no internet access, collects nothing, and keeps nothing: files are held in memory only while open and are erased when you clear them or close the app.")
                Link("Read the privacy policy on the web", destination: Self.privacyPolicy)
            }
            .padding()
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: cameBack, initial: true) { _, cameBack in
            guard cameBack else { return }
            // Closing a document removes what had the focus, so give it to the first button.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                keyboardOnUpload = true
                voiceOverOnUpload = true
            }
        }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            Label("eazyConverter", systemImage: "lock.doc")
                .font(.title)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
