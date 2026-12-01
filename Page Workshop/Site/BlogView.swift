//
//  BlogView.swift
//  Page Workshop
//
//  // REM: The Blog section (iWeb's entries list): pick a section, see its entries newest first,
//  // REM: tap one to open its page in the editor (one tap, his rule), New Entry to write one,
//  // REM: Delete Entry to take one down. Every change is ONE commit, so git History can always
//  // REM: bring an entry back — the safety net iWeb never had.
//

import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct BlogView: View {
    @Environment(AccountModel.self) private var account
    let files: [GitHubTreeEntry]
    let openPage: (String) -> Void
    /// The window's one Refresh button bumps this; a change reloads this screen (Grok's audit a4f1266).
    var refreshCount = 0
    let onPublished: () -> Void

    @State private var sections: [BlogSection] = []
    @State private var selected: BlogSection?
    @State private var entries: [BlogEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showingNewEntry = false
    @State private var pendingDelete: BlogEntry?
    @State private var isWorking = false

    static let hubPath = "blog.html"

    var body: some View {
        Form {
            if sections.isEmpty && !isLoading {
                Section {
                    Text("This website has no blog hub (\(Self.hubPath)) with section tabs, so there's no blog to show.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Picker("Section", selection: $selected) {
                        ForEach(sections) { section in
                            Text(section.title).tag(Optional(section))
                        }
                    }
                    .accessibilityLabel("Blog section")
                    if let subtitle = selected?.subtitle, !subtitle.isEmpty {
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                }

                Section(entriesHeader) {
                    if isLoading {
                        ProgressView()
                    }
                    ForEach(entries) { entry in
                        HStack {
                            Button {
                                openPage(entry.path)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.title).font(.headline)
                                    if !entry.meta.isEmpty {
                                        Text(entry.meta).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    if !entry.summary.isEmpty {
                                        Text(entry.summary).lineLimit(2).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(entry.title)
                            .accessibilityHint("Opens this entry in the editor")
                            #if os(macOS)
                            // REM: Grok 17:40 + 18:17: a Mac has no swipe, so Delete is a visible button
                            // REM: BESIDE the row (a sibling, so a click on it can never open the entry).
                            Button(role: .destructive) { pendingDelete = entry } label: {
                                Label("Delete Entry", systemImage: "trash")
                            }
                            .buttonStyle(.borderless)
                            .labelStyle(.iconOnly)
                            .help("Delete Entry")
                            .accessibilityLabel("Delete \(entry.title)")
                            #endif
                        }
                        .swipeActions {
                            Button("Delete Entry", role: .destructive) { pendingDelete = entry }
                        }
                        .contextMenu {
                            Button("Delete Entry", role: .destructive) { pendingDelete = entry }
                        }
                        .accessibilityAction(named: "Delete Entry") { pendingDelete = entry }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Blog")
        .toolbar {
            ToolbarItem {
                Button {
                    showingNewEntry = true
                } label: {
                    Label("New Entry", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(selected == nil || isWorking)
                .accessibilityLabel("New entry")
            }
        }
        .sheet(isPresented: $showingNewEntry) {
            if let selected {
                NewEntryView(section: selected, sections: sections) { draft, section in
                    try await create(draft, in: section)
                }
            }
        }
        .confirmationDialog(
            "Delete \u{201C}\(pendingDelete?.title ?? "")\u{201D}?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Entry", role: .destructive) {
                if let entry = pendingDelete { Task { await delete(entry) } }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Its card and its page come off the website in one change. The change is kept in the website's history, so it can be restored.")
        }
        .task(id: refreshCount) { await loadSections() }
        .onChange(of: selected) { Task { await loadEntries() } }
        .gitHubLink(.file(Self.hubPath, repo: account.repositoryName, branch: account.branchName, noun: "Blog"))
    }

    private var entriesHeader: String {
        switch entries.count {
        case 0: "No entries yet"
        case 1: "1 entry"
        default: "\(entries.count) entries"
        }
    }

    // MARK: Loading

    private func entry(for path: String) -> GitHubTreeEntry? {
        files.first { $0.path == path }
    }

    private func text(at path: String) async throws -> (text: String, sha: String)? {
        guard let client = account.client, let repo = account.repositoryName,
              let file = entry(for: path) else { return nil }
        return (try await client.text(of: repo, blobSHA: file.sha), file.sha)
    }

    private func loadSections() async {
        isLoading = true
        errorMessage = nil
        do {
            if let hub = try await text(at: Self.hubPath) {
                sections = BlogFormat.sections(fromHub: hub.text).filter { entry(for: $0.path) != nil }
            }
            if selected == nil || !sections.contains(where: { $0 == selected }) {
                selected = sections.first
            }
            await loadEntries()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadEntries() async {
        guard let selected else { entries = []; return }
        isLoading = true
        do {
            entries = try await text(at: selected.path).map { BlogFormat.entries(fromSection: $0.text) } ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: Publishing

    private func create(_ draft: BlogDraft, in section: BlogSection) async throws {
        guard let client = account.client, let repo = account.repositoryName,
              let branch = account.branchName else { return }
        guard let page = try await text(at: section.path) else { throw BlogError.noCardSpot(section.path) }

        let sectionEntries = BlogFormat.entries(fromSection: page.text)
        let folder = BlogFormat.folder(for: section, entries: sectionEntries)
        let slug = BlogFormat.slug(draft.title)
        let entryPath = "\(folder)/\(slug).html"
        if entry(for: entryPath) != nil { throw BlogError.alreadyExists(entryPath) }

        // The look of a new entry is copied from an existing entry page: this section's newest,
        // else the first entry page anywhere on the blog.
        var templatePath = sectionEntries.first.map(\.path).flatMap { entry(for: $0) != nil ? $0 : nil }
        if templatePath == nil {
            for other in sections where other != section {
                if let o = try await text(at: other.path),
                   let first = BlogFormat.entries(fromSection: o.text).first(where: { entry(for: $0.path) != nil }) {
                    templatePath = first.path
                    break
                }
            }
        }
        guard let templatePath, let template = try await text(at: templatePath) else { throw BlogError.noTemplate }

        var binary: [String: Data] = [:]
        let imagePath: String
        if let photo = draft.photo {
            imagePath = "media/blog/\(slug).jpg"
            binary[imagePath] = photo
        } else {
            imagePath = placeholderImage(sectionEntries: sectionEntries) ?? ""
        }

        let depth = folder.split(separator: "/").count
        let newPage = try BlogFormat.entryPage(
            for: draft, template: template.text, section: section, depth: depth, imagePath: imagePath
        )
        let card = BlogFormat.card(for: draft, entryPath: entryPath, imagePath: imagePath)
        let newSection = try BlogFormat.insert(card: card, intoSection: page.text, sectionPath: section.path)

        try await client.publish(
            [entryPath: newPage, section.path: newSection],
            expected: [entryPath: nil, section.path: page.sha],
            binary: binary,
            message: "Blog: new entry \u{201C}\(draft.title)\u{201D} in \(section.title)",
            to: repo,
            branch: branch
        )
        onPublished()
    }

    private func delete(_ blogEntry: BlogEntry) async {
        guard let client = account.client, let repo = account.repositoryName,
              let branch = account.branchName, let selected else { return }
        isWorking = true
        errorMessage = nil
        do {
            guard let page = try await text(at: selected.path) else { throw BlogError.cardNotFound(selected.path) }
            let newSection = try BlogFormat.remove(entryPath: blogEntry.path, fromSection: page.text, sectionPath: selected.path)
            var expected: [String: String?] = [selected.path: page.sha]
            var deletions: [String] = []
            if let file = entry(for: blogEntry.path) {
                expected[blogEntry.path] = file.sha
                deletions.append(blogEntry.path)
            }
            try await client.publish(
                [selected.path: newSection],
                expected: expected,
                deletions: deletions,
                message: "Blog: deleted entry \u{201C}\(blogEntry.title)\u{201D} from \(selected.title)",
                to: repo,
                branch: branch
            )
            entries.removeAll { $0 == blogEntry }
            onPublished()
        } catch {
            errorMessage = error.localizedDescription
        }
        isWorking = false
    }

    /// The website's own placeholder image, used when an entry has no photo (iWeb's placeholder).
    /// REM: Grok 17:40: never bake one site's file names into the app. Found from the site itself:
    /// REM: a card in this section already using a placeholder, else any image file named
    /// REM: "placeholder" on the site. None found → the card has no picture.
    private func placeholderImage(sectionEntries: [BlogEntry]) -> String? {
        let isPlaceholder: (String) -> Bool = { $0.range(of: "placeholder", options: .caseInsensitive) != nil }
        if let used = sectionEntries.compactMap(\.thumbnail).first(where: isPlaceholder) {
            return used
        }
        let images: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
        return files.first {
            isPlaceholder($0.name) && images.contains(($0.path as NSString).pathExtension.lowercased())
        }?.path
    }
}

// MARK: - New Entry

struct NewEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State var section: BlogSection
    let sections: [BlogSection]
    let publish: (BlogDraft, BlogSection) async throws -> Void

    @State private var draft = BlogDraft()
    @State private var pickedItem: PhotosPickerItem?
    @State private var preview: Image?
    @State private var isPublishing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Section", selection: $section) {
                        ForEach(sections) { Text($0.title).tag($0) }
                    }
                    TextField("Title", text: $draft.title)
                        .accessibilityLabel("Title")
                    DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                    TextField("After the date (optional)", text: $draft.note, prompt: Text("e.g. Production Release"))
                        .accessibilityLabel("After the date")
                }

                Section("Photo") {
                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        if let preview {
                            preview
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            Label("Choose a Photo", systemImage: "photo.badge.plus")
                        }
                    }
                    .accessibilityLabel(preview == nil ? "Choose a photo" : "Change photo")
                    if preview != nil {
                        Button("Use the Placeholder Instead", role: .destructive) {
                            pickedItem = nil
                            preview = nil
                            draft.photo = nil
                        }
                        .accessibilityLabel("Remove photo")
                    } else {
                        Text("Without a photo, the website's placeholder image is used.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Summary") {
                    TextField("Shown on the section page", text: $draft.summary, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityLabel("Summary")
                }

                Section {
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 220)
                        .accessibilityLabel("Entry text")
                } header: {
                    Text("Entry")
                } footer: {
                    Text("Leave a blank line to start a new paragraph. After publishing, the entry opens in the editor for anything more.")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Entry")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isPublishing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isPublishing {
                        ProgressView()
                    } else {
                        Button("Publish") { Task { await send() } }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canPublish)
                            .accessibilityLabel("Publish entry")
                    }
                }
            }
            .onChange(of: pickedItem) { Task { await loadPhoto() } }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
    }

    private var canPublish: Bool {
        !draft.title.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.summary.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() async {
        isPublishing = true
        errorMessage = nil
        do {
            try await publish(draft, section)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isPublishing = false
    }

    private func loadPhoto() async {
        guard let pickedItem else { return }
        do {
            guard let data = try await pickedItem.loadTransferable(type: Data.self),
                  let jpeg = Self.webJPEG(from: data) else {
                errorMessage = "That photo couldn't be read. Try another one."
                return
            }
            draft.photo = jpeg
            if let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                preview = Image(decorative: cg, scale: 1)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Any photo (HEIC included) as a JPEG every browser shows, at most 1600 px on its long side,
    /// turned upright, with location and camera details left out.
    static func webJPEG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
