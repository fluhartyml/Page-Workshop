//
//  SupportView.swift
//  Page Workshop
//
//  // REM: The Support section: the apps support/index.html lists (App Store, then TestFlight
//  // REM: beta), one tap to open a support page in the editor, New Support Page, and Mark as
//  // REM: Live for a beta app that reached the App Store. Each change is ONE commit.
//

import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct SupportView: View {
    @Environment(AccountModel.self) private var account
    let files: [GitHubTreeEntry]
    let openPage: (String) -> Void
    /// The window's one Refresh button bumps this; a change reloads this screen (Grok's audit a4f1266).
    var refreshCount = 0
    let onPublished: () -> Void

    @State private var index: SupportIndex?
    @State private var isLoading = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showingNew = false
    @State private var pendingLive: SupportApp?

    var body: some View {
        Form {
            if let index {
                Section("On the App Store") {
                    if index.live.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(index.live) { app in row(app) }
                }
                Section("Beta on TestFlight") {
                    if index.beta.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(index.beta) { app in
                        HStack {
                            row(app)
                            #if os(macOS)
                            // REM: A Mac has no swipe: the action is a visible button beside the row.
                            Button("Mark as Live") { pendingLive = app }
                                .accessibilityLabel("Mark \(app.name) as live")
                            #endif
                        }
                            .swipeActions {
                                Button("Mark as Live") { pendingLive = app }.tint(.green)
                            }
                            .contextMenu {
                                Button("Mark as Live") { pendingLive = app }
                            }
                            .accessibilityAction(named: "Mark as Live") { pendingLive = app }
                    }
                }
            } else if isLoading {
                ProgressView()
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Support")
        .toolbar {
            ToolbarItem {
                Button {
                    showingNew = true
                } label: {
                    Label("New Support Page", systemImage: "doc.badge.plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(index == nil || isWorking)
                .accessibilityLabel("New support page")
            }
        }
        .sheet(isPresented: $showingNew) {
            NewSupportPageView { draft in try await create(draft) }
        }
        .confirmationDialog(
            "Move \u{201C}\(pendingLive?.name ?? "")\u{201D} to the App Store list?",
            isPresented: Binding(get: { pendingLive != nil }, set: { if !$0 { pendingLive = nil } }),
            titleVisibility: .visible
        ) {
            Button("Mark as Live") {
                if let app = pendingLive { Task { await markLive(app) } }
            }
            Button("Cancel", role: .cancel) { pendingLive = nil }
        } message: {
            Text("Its TestFlight Join link comes off the support index. Its support page stays as it is.")
        }
        .task(id: refreshCount) { await load() }
        .gitHubLink(.folder((SupportFormat.indexPath as NSString).deletingLastPathComponent,
                            repo: account.repositoryName, branch: account.branchName, noun: "Support Pages"))
    }

    private func row(_ app: SupportApp) -> some View {
        Button {
            openPage(app.path)
        } label: {
            HStack {
                Text(app.name)
                Spacer()
                Text(app.path).font(.footnote).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!files.contains { $0.path == app.path })
        .accessibilityLabel(app.name)
        .accessibilityHint("Opens its support page in the editor")
    }

    // MARK: Loading

    private func file(_ path: String) -> GitHubTreeEntry? { files.first { $0.path == path } }

    private func text(at path: String) async throws -> (text: String, sha: String)? {
        guard let client = account.client, let repo = account.repositoryName, let f = file(path) else { return nil }
        return (try await client.text(of: repo, blobSHA: f.sha), f.sha)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            index = try await text(at: SupportFormat.indexPath).map { SupportFormat.index(from: $0.text) }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: Publishing

    private func create(_ draft: SupportDraft) async throws {
        guard let client = account.client, let repo = account.repositoryName,
              let branch = account.branchName else { return }
        guard let indexFile = try await text(at: SupportFormat.indexPath) else { throw SupportError.noIndex }
        let current = SupportFormat.index(from: indexFile.text)

        let slug = SupportFormat.pageName(for: draft.name)
        let pagePath = "\(SupportFormat.folder)/\(slug).html"
        if file(pagePath) != nil { throw SupportError.alreadyExists(pagePath) }

        // The look comes from an existing page in support/: one with an icon hero first.
        var template: String?
        let candidates = (current.live + current.beta).map(\.path).filter { $0.hasPrefix(SupportFormat.folder + "/") }
        for path in candidates {
            if let t = try await text(at: path) {
                if template == nil { template = t.text }
                if t.text.contains(#"class="hero""#) { template = t.text; break }
            }
        }
        if template == nil { template = indexFile.text }
        guard let template else { throw SupportError.noTemplate }

        var binary: [String: Data] = [:]
        var iconPath: String?
        if let icon = draft.icon {
            let path = "media/\(slug)/\(slug)-icon.png"
            binary[path] = icon
            iconPath = path
        }

        let page = try SupportFormat.page(for: draft, template: template, iconPath: iconPath, email: current.email)
        var changes = [pagePath: page]
        var expected: [String: String?] = [pagePath: nil]
        if draft.listing != .unlisted {
            changes[SupportFormat.indexPath] = try SupportFormat.add(draft, pagePath: pagePath, toIndex: indexFile.text)
            expected[SupportFormat.indexPath] = indexFile.sha
        }

        try await client.publish(
            changes, expected: expected, binary: binary,
            message: "Support: new page for \(draft.name)", to: repo, branch: branch
        )
        onPublished()
        await load()
    }

    private func markLive(_ app: SupportApp) async {
        guard let client = account.client, let repo = account.repositoryName,
              let branch = account.branchName else { return }
        isWorking = true
        errorMessage = nil
        do {
            guard let indexFile = try await text(at: SupportFormat.indexPath) else { throw SupportError.noIndex }
            let updated = try SupportFormat.markLive(app, in: indexFile.text)
            try await client.publish(
                [SupportFormat.indexPath: updated], expected: [SupportFormat.indexPath: indexFile.sha],
                message: "Support: \(app.name) is live on the App Store", to: repo, branch: branch
            )
            onPublished()
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
        isWorking = false
    }
}

// MARK: - New Support Page

struct NewSupportPageView: View {
    @Environment(\.dismiss) private var dismiss
    let publish: (SupportDraft) async throws -> Void

    @State private var draft = SupportDraft()
    @State private var pickedItem: PhotosPickerItem?
    @State private var preview: Image?
    @State private var isPublishing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("App name", text: $draft.name)
                        .accessibilityLabel("App name")
                    TextField("One line about it", text: $draft.subtitle, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityLabel("One line about it")
                    Picker("Listed", selection: $draft.listing) {
                        ForEach(SupportDraft.Listing.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if draft.listing != .unlisted {
                        TextField(draft.listing == .beta ? "TestFlight join link" : "App Store link", text: $draft.storeLink)
                            .accessibilityLabel(draft.listing == .beta ? "TestFlight join link" : "App Store link")
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #endif
                    }
                    TextField("Source code link (optional)", text: $draft.sourceLink)
                        .accessibilityLabel("Source code link")
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #endif
                } footer: {
                    Text(footerText)
                }

                Section("App Icon") {
                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        if let preview {
                            preview.resizable().scaledToFit().frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 22))
                        } else {
                            Label("Choose the App Icon", systemImage: "app.badge")
                        }
                    }
                    .accessibilityLabel(preview == nil ? "Choose the app icon" : "Change the app icon")
                    if preview != nil {
                        Button("No Icon", role: .destructive) {
                            pickedItem = nil; preview = nil; draft.icon = nil
                        }
                        .accessibilityLabel("Remove icon")
                    }
                }

                textSection("What it does", text: $draft.whatItDoes)
                textSection("Getting started", text: $draft.gettingStarted)
                textSection("Common problems", text: $draft.problems)
                textSection("Credits", text: $draft.credits,
                            note: "List other people's code here. The page adds the line that this app's copyright claims none of it.")

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Support Page")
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
                            .accessibilityLabel("Publish support page")
                    }
                }
            }
            .onChange(of: pickedItem) { Task { await loadIcon() } }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 680)
        #endif
    }

    private var footerText: String {
        let page = "support/\(SupportFormat.pageName(for: draft.name)).html"
        switch draft.listing {
        case .appStore: return "Makes \(page) and adds the app to the App Store list, in alphabetical order."
        case .beta: return "Makes \(page) and adds the app to the TestFlight beta list with a Join link."
        case .unlisted: return "Makes \(page) only. The support index lists App Store and beta apps, so this one isn't added."
        }
    }

    private func textSection(_ title: String, text: Binding<String>, note: String? = nil) -> some View {
        Section {
            TextEditor(text: text)
                .frame(minHeight: 100)
                .accessibilityLabel(title)
        } header: {
            Text(title)
        } footer: {
            Text(note ?? "Optional. A blank line starts a new paragraph; lines starting with \u{201C}- \u{201D} become a list.")
        }
    }

    private var canPublish: Bool {
        let filled = { (s: String) in !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let linkOK = draft.listing == .unlisted || filled(draft.storeLink)
        return filled(draft.name) && filled(draft.subtitle) && linkOK
    }

    private func send() async {
        isPublishing = true
        errorMessage = nil
        do {
            try await publish(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isPublishing = false
    }

    private func loadIcon() async {
        guard let pickedItem else { return }
        do {
            guard let data = try await pickedItem.loadTransferable(type: Data.self),
                  let png = Self.iconPNG(from: data) else {
                errorMessage = "That image couldn't be read. Try another one."
                return
            }
            draft.icon = png
            if let source = CGImageSourceCreateWithData(png as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                preview = Image(decorative: cg, scale: 1)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The icon as a PNG at most 512 px, which is plenty for the page's hero.
    static func iconPNG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
