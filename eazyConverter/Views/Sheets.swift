import SwiftUI
import UniformTypeIdentifiers

/// Type or paste text, then explore or convert it like any other document.
/// Markdown marks (# headings, - lists, | tables) become real structure.
struct PasteTextSheet: View {
    let onOpen: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @FocusState private var focus: Field?
    private enum Field { case title, text }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                        .focused($focus, equals: .title)
                }
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 220)
                        .focused($focus, equals: .text)
                        .accessibilityLabel("Text")
                        .accessibilityHint("Start a line with # for a heading or - for a list item.")
                } header: {
                    Text("Text")
                } footer: {
                    Text("Start a line with # for a heading, - for a bullet, or 1. for a numbered item.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Type or paste text")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open") {
                        onOpen(text, title.isEmpty ? "Untitled" : title)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .onAppear { focus = .title }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
    }
}

/// Makes a high-contrast PNG from text. The text is embedded in the file as its
/// description, and shown here as the preview's accessibility label.
struct TextToImageSheet: View {
    let initialText: String
    let title: String
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var fontSize: Double = 40
    @State private var theme: TextImageRenderer.Theme = .blackOnWhite
    @State private var exportFile: ExportFile?
    @State private var showExporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .accessibilityLabel("Text for the picture")
                }
                Section("Look") {
                    Stepper(value: $fontSize, in: 16...120, step: 4) {
                        Text("Text size: \(Int(fontSize)) points")
                    }
                    Picker("Colors", selection: $theme) {
                        ForEach(TextImageRenderer.Theme.allCases) { t in
                            Text(t.name).tag(t)
                        }
                    }
                }
                Section("Preview") {
                    preview
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Picture from text")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save picture…") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            .onAppear { if text.isEmpty { text = String(initialText.prefix(5000)) } }
            .fileExporter(isPresented: $showExporter, document: exportFile, contentType: .png,
                          defaultFilename: safeFileName(title)) { result in
                switch result {
                case .success(let url): announceAfterClosing("Picture saved as \(url.lastPathComponent)")
                case .failure: announceAfterClosing("The picture wasn't saved")
                }
                exportFile = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
    }

    @ViewBuilder
    private var preview: some View {
        if !text.isEmpty,
           let cg = TextImageRenderer.image(text: String(text.prefix(1500)), fontSize: CGFloat(fontSize), theme: theme, width: 1200) {
            Image(cg, scale: 1, label: Text("Preview picture. Its text reads: \(String(text.prefix(300)))"))
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 320)
        } else {
            Text("Type some text to see a preview.")
                .foregroundStyle(.secondary)
        }
    }

    private func save() {
        guard let cg = TextImageRenderer.image(text: text, fontSize: CGFloat(fontSize), theme: theme),
              let data = TextImageRenderer.png(cg, altText: text, title: title) else {
            announce("The text is too long for one picture. Shorten it and try again.")
            return
        }
        exportFile = ExportFile(data: data)
        showExporter = true
    }
}

#if os(macOS)
/// A list to choose one thing from, the way Mac lists work: it has the keyboard when it
/// opens, the arrow keys move and VoiceOver reads each item, Return chooses.
/// A list of buttons can't do that: the arrow keys do nothing in it.
struct ChoiceList<ID: Hashable>: View {
    struct Choice: Identifiable {
        let id: ID
        let title: String
        var spoken: String?
        var indent: CGFloat = 0
    }

    let name: String
    /// What the button, and Return, does: "Save" or "Go".
    let action: String
    let choices: [Choice]
    let choose: (ID) -> Void
    @State private var selected: ID?
    @FocusState private var focused: Bool

    var body: some View {
        List(choices, selection: $selected) { choice in
            Text(choice.title)
                .padding(.leading, choice.indent)
                .accessibilityLabel(choice.spoken ?? choice.title)
        }
        .accessibilityLabel(name)
        .focused($focused)
        // Double-click, and Return while the list has the keyboard.
        .contextMenu(forSelectionType: ID.self) { _ in } primaryAction: { ids in
            if let id = ids.first { choose(id) }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action) { if let selected { choose(selected) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected == nil)
            }
        }
        .onAppear {
            selected = choices.first?.id
            focused = true
        }
    }
}
#endif

/// The formats as a plain list, for Command-Shift-S and the Document menu.
struct ConvertSheet: View {
    let save: (ExportFormat) -> Void
    let savePicture: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            #if os(macOS)
            ChoiceList(name: "Formats", action: "Save", choices: ExportFormat.allCases.map {
                .init(id: $0.rawValue, title: $0.title)
            } + [.init(id: "picture", title: "Picture (PNG)")]) { id in
                if let format = ExportFormat(rawValue: id) { save(format) } else { savePicture() }
                dismiss()
            }
            .navigationTitle("Convert and save")
            .toolbar { cancelButton }
            #else
            List {
                ForEach(ExportFormat.allCases) { format in
                    Button("Save as \(format.title)…") {
                        save(format)
                        dismiss()
                    }
                }
                Button("Save as picture (PNG)…") {
                    savePicture()
                    dismiss()
                }
            }
            .navigationTitle("Convert and save")
            .toolbar { cancelButton }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 320)
        #endif
    }

    private var cancelButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
        }
    }
}
