//
//  PageEditorView.swift
//  Page Workshop
//
//  // REM: Edit one file, preview it, publish it as one commit.
//  // REM: Code · Visual · Preview segmented control (his yes 2026-11-30; HIG segmented controls:
//  // REM: "switch between closely related subviews"). On iPad and Mac, Code keeps the live
//  // REM: preview beside it (build 6, which he saw working); on iPhone each view is full screen. Every control has a visible button — no overflow menus, nothing
//  // REM: that only works with a modifier key (Sticky Keys) — plus a keyboard shortcut and a
//  // REM: VoiceOver label.
//

import SwiftUI
import WebKit

struct PageEditorView: View {
    @Environment(AccountModel.self) private var account
    let file: GitHubTreeEntry
    let files: [GitHubTreeEntry]
    var onPublished: () -> Void = {}

    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var text = ""
    @State private var original = ""
    @State private var baseSHA: String?
    @State private var isLoading = true
    @State private var mode: Mode = .code
    @State private var page = WebPage()
    @State private var visual = VisualEditor()
    @State private var visualAvailable = true
    @State private var showLinkPrompt = false
    @State private var linkURL = "https://"
    @State private var commitMessage = ""
    @State private var isPublishing = false
    @State private var showPublish = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var showUndoConfirm = false
    @State private var siteAddress: URL?
    @State private var moveHint: String?
    /// True after a draft failed to save, so the alert shows once, not on every keystroke.
    @State private var draftSaveFailed = false
    @State private var showReloadConfirm = false
    @Environment(\.windowRefresh) private var windowRefresh

    private var hasChanges: Bool { text != original }
    private var sideBySide: Bool { sizeClass != .compact }

    enum Mode: String, CaseIterable, Identifiable {
        case code = "Code", visual = "Rich", preview = "Preview"
        var id: Self { self }
    }

    var body: some View {
        // REM: Grok's audit: no hand-made red and green banners. Errors are a standard alert;
        // REM: a status line is a plain Label.
        VStack(spacing: 0) {
            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle")
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // REM: Crash 2026-12-01 (build 33, his screen): WebKit stops the app when a WebPage is put
            // REM: in a new WebView while an old one still shows it. Switching views, Refresh and
            // REM: loading used to rebuild the WebViews. Now each WebView is made once per editor and
            // REM: only shown or hidden; loading is drawn over the panes instead of replacing them.
            ZStack {
                HStack(spacing: 0) {
                    if mode == .code {
                        editor
                        if sideBySide { Divider() }
                    }
                    preview
                        .frame(maxWidth: showsPreview ? .infinity : 0)
                        .opacity(showsPreview ? 1 : 0)
                        .allowsHitTesting(showsPreview)
                        .accessibilityHidden(!showsPreview)
                }
                visualView
                    .opacity(mode == .visual ? 1 : 0)
                    .allowsHitTesting(mode == .visual)
                    .accessibilityHidden(mode != .visual)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isLoading ? 0 : 1)
            .overlay {
                if isLoading {
                    ProgressView("Opening \(file.name)…")
                }
            }
        }
        // REM: Grok's audit: on iPhone the picker in the title spot hid the page name. In compact
        // REM: width it sits in a bar under the title instead, so the name stays.
        .safeAreaBar(edge: .top, spacing: 0) {
            if !sideBySide {
                modePicker
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(file.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .gitHubLink(.file(file.path, repo: account.repositoryName, branch: account.branchName, noun: "Page"))
        .sheet(isPresented: $showPublish) { publishSheet }
        .task(id: file.path) { await open() }
        // REM: His word 2026-12-01: "it needs to refresh when pressed". Refresh always reads the
        // REM: page again from GitHub; with unpublished changes it asks first (Grok's rule).
        .onChange(of: windowRefresh?.count) {
            if hasChanges { showReloadConfirm = true } else { Task { await reloadFromGitHub() } }
        }
        .confirmationDialog("Reload \(file.name) from GitHub?", isPresented: $showReloadConfirm, titleVisibility: .visible) {
            Button("Reload", role: .destructive) { Task { await reloadFromGitHub() } }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Your unpublished changes to this page are thrown away.")
        }
        .task(id: mode) { await enter(mode) }
        .task(id: mode == .visual) { await keepVisualSynced() }
        .alert("Add a Link", isPresented: $showLinkPrompt) {
            TextField("Web address", text: $linkURL)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Add Link") { Task { await visual.link(linkURL) } }
        } message: {
            Text("Select the words first, then add the address they should open.")
        }
        .onChange(of: text) { _, newValue in saveDraft(newValue) }
        .focusedSceneValue(\.editorMode, $mode)
    }

    // MARK: Pieces

    private var editor: some View {
        TextEditor(text: $text)
            .font(.body.monospaced())
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .scrollContentBackground(.hidden)
            .padding(8)
            .accessibilityLabel("Page text")
    }

    private var preview: some View {
        WebView(page)
            .accessibilityLabel("Preview")
            .task(id: text) {
                // Debounce typing so the preview isn't rebuilt on every key.
                try? await Task.sleep(for: .milliseconds(600))
                await refreshPreview()
            }
    }

    /// The preview shows beside the code on wide screens, or on its own in Preview.
    private var showsPreview: Bool { mode == .preview || (mode == .code && sideBySide) }

    private var visualView: some View {
        WebView(visual.page)
            .accessibilityLabel("Rich editor")
            // REM: Grok's audit d9171c6: safeAreaBar (iOS/macOS 26) is Apple's host for a custom bar of controls.
            // REM: The bar exists only in Rich, so its ⌘B/⌘I shortcuts don't fire from Code or Preview.
            .safeAreaBar(edge: sideBySide ? .top : .bottom, spacing: 0) {
                if mode == .visual && visualAvailable { formatBar }
            }
            .overlay {
                if !visualAvailable {
                    ContentUnavailableView(
                        "Rich Editing Isn’t Available",
                        systemImage: "doc.richtext",
                        description: Text(visual.errorMessage ?? "Use Code for this file.")
                    )
                    .background(.background)
                }
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if sideBySide {
            ToolbarItem(placement: .principal) { modePicker }
        }
        ToolbarItemGroup {
            // REM: Grok's audit afdd4ec: throwing away a draft is destructive, so it asks first.
            Button(role: .destructive) {
                showUndoConfirm = true
            } label: {
                Label("Undo All Changes", systemImage: "arrow.uturn.backward")
            }
            .disabled(!hasChanges)
            .keyboardShortcut("z", modifiers: [.command, .option])
            .accessibilityLabel("Undo changes")
            .confirmationDialog("Undo all changes to \(file.name)?", isPresented: $showUndoConfirm, titleVisibility: .visible) {
                Button("Undo All Changes", role: .destructive) { undoAll() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your unpublished changes are thrown away. The published page isn't touched.")
            }

            Button {
                Task {
                    await pullVisualEdits()
                    commitMessage = "Update \(file.path)"
                    showPublish = true
                }
            } label: {
                Label("Publish", systemImage: "paperplane")
            }
            .disabled(!hasChanges || isPublishing)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Publish")
        }
    }

    private var modePicker: some View {
        Picker("View", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityLabel("View")
    }

    // MARK: Format bar
    // REM: Grok's audit 2275225: seven buttons in a system toolbar can still spill into the "…"/More
    // REM: menu on a small iPhone or a split iPad (his rule: no overflow menus). So the format bar is
    // REM: our own bar: one row when it fits, two rows when it doesn't (contingent sizing, his 11-14
    // REM: word) — every button always visible. Chosen by size class, not device, so a compact iPad
    // REM: gets the same bar. Bottom on compact (like Notes and Mail), top on regular width.

    private var formatBar: some View {
        VStack(spacing: 4) {
            if let moveHint {
                Label(moveHint, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { textButtons; moveButtons }
                VStack(spacing: 4) {
                    HStack(spacing: 4) { textButtons }
                    HStack(spacing: 4) { moveButtons }
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ViewBuilder
    private var textButtons: some View {
        barButton("Bold", "bold") { Task { await visual.bold() } }
            .keyboardShortcut("b", modifiers: .command)
        barButton("Italic", "italic") { Task { await visual.italic() } }
            .keyboardShortcut("i", modifiers: .command)
        barButton("Heading", "textformat.size.larger") { Task { await visual.heading() } }
            .keyboardShortcut("h", modifiers: [.command, .option])
        barButton("Body Text", "text.alignleft") { Task { await visual.paragraph() } }
            .keyboardShortcut("0", modifiers: [.command, .option])
        barButton("Link", "link") { linkURL = "https://"; showLinkPrompt = true }
            .keyboardShortcut("k", modifiers: .command)
    }

    @ViewBuilder
    private var moveButtons: some View {
        barButton("Move Up", "arrow.up.to.line") { Task { await move(-1) } }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .help("Move the chosen block up. Or drag the blue handle beside it.")
        barButton("Move Down", "arrow.down.to.line") { Task { await move(1) } }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .help("Move the chosen block down. Or drag the blue handle beside it.")
    }

    private func barButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func move(_ direction: Int) async {
        switch await visual.moveBlock(direction) {
        case .moved: moveHint = nil
        case .noBlock: moveHint = "Tap the block you want to move first."
        case .atEdge: moveHint = direction < 0 ? "That block is already at the top." : "That block is already at the bottom."
        }
    }

    private var publishSheet: some View {
        NavigationStack {
            Form {
                Section("What Changed") {
                    TextField("Describe your change", text: $commitMessage, axis: .vertical)
                        .accessibilityLabel("Change note")
                }
                Section {
                    Text("Publishing saves \(file.path) to \(repo) on \(branch). Your website updates a minute or two later.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Publish")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showPublish = false }
                        .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await publish() }
                    } label: {
                        if isPublishing { ProgressView() } else { Text("Publish") }
                    }
                    .disabled(commitMessage.trimmingCharacters(in: .whitespaces).isEmpty || isPublishing)
                    .accessibilityLabel("Publish now")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 260)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func undoAll() {
        text = original
        DraftStore.discard(repo: repo, branch: branch, path: file.path)
        // Reload Visual too, or its next sync would bring the undone edits back.
        if mode == .visual { Task { await enter(.visual) } }
    }

    // MARK: Work

    private var repo: String { account.repositoryName ?? "" }
    private var branch: String { account.branchName ?? "" }

    private func open() async {
        guard let client = account.client else { return }
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        await loadSiteAddress(client)
        do {
            let current = try await client.text(of: repo, blobSHA: file.sha)
            original = current
            baseSHA = file.sha
            if let draft = DraftStore.load(repo: repo, branch: branch, path: file.path),
               draft.baseSHA == file.sha, draft.text != current {
                text = draft.text
                statusMessage = "Your unpublished changes from \(draft.saved.formatted(date: .abbreviated, time: .shortened)) are back."
            } else {
                text = current
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        await enter(mode)
    }

    /// Reads the page's newest version on the branch straight from GitHub (not the sidebar's list,
    /// which may still be loading) and throws away any draft.
    private func reloadFromGitHub() async {
        guard !isPublishing, let client = account.client else { return }
        errorMessage = nil
        do {
            guard let sha = try await client.currentBlobSHA(of: repo, path: file.path, branch: branch) else {
                errorMessage = "\(file.name) isn't on \(branch) anymore."
                return
            }
            let current = try await client.text(of: repo, blobSHA: sha)
            DraftStore.discard(repo: repo, branch: branch, path: file.path)
            isLoading = true
            original = current
            text = current
            baseSHA = sha
            statusMessage = nil
            isLoading = false
            await enter(mode)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Switching views: leaving Visual brings its edits into the code first.
    private func enter(_ newMode: Mode) async {
        guard !isLoading else { return }
        if newMode != .visual { await pullVisualEdits() }
        switch newMode {
        case .visual:
            guard let client = account.client else { return }
            let renderer = PreviewRenderer(client: client, repo: repo, files: files)
            visualAvailable = await visual.load(text, renderer: renderer, baseURL: pageBaseURL)
        case .code, .preview:
            await refreshPreview()
        }
    }

    /// While in Visual, copy edits into the page text every couple of seconds so drafts are saved.
    private func keepVisualSynced() async {
        while mode == .visual && !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            await pullVisualEdits()
        }
    }

    private func pullVisualEdits() async {
        do {
            if let edited = try await visual.editedSource() { text = edited }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveDraft(_ value: String) {
        guard !isLoading else { return }
        if value == original {
            DraftStore.discard(repo: repo, branch: branch, path: file.path)
        } else {
            do {
                try DraftStore.save(Draft(text: value, baseSHA: baseSHA, saved: .now),
                                    repo: repo, branch: branch, path: file.path)
                draftSaveFailed = false
            } catch {
                if !draftSaveFailed { errorMessage = DraftStore.failureMessage(error) }
                draftSaveFailed = true
            }
        }
    }

    private func refreshPreview() async {
        guard mode != .visual, let client = account.client else { return }
        let renderer = PreviewRenderer(client: client, repo: repo, files: files)
        let html = await renderer.render(text)
        page.load(html: html, baseURL: pageBaseURL)
    }

    private var pageBaseURL: URL {
        let folder = (file.path as NSString).deletingLastPathComponent
        return folder.isEmpty ? siteBaseURL : siteBaseURL.appendingPathComponent(folder + "/")
    }

    /// Where the live site is, so the preview can load its images and links.
    /// REM: Grok's audit afdd4ec: use the address GitHub Pages reports (custom domain or project
    /// REM: site), the same one Overview shows; owner.github.io is only the fallback.
    private var siteBaseURL: URL {
        if let siteAddress { return siteAddress }
        let owner = repo.split(separator: "/").first.map(String.init) ?? ""
        return URL(string: "https://\(owner).github.io/")!
    }

    private func loadSiteAddress(_ client: GitHubClient) async {
        guard siteAddress == nil, let pages = try? await client.pages(of: repo) else { return }
        var address: URL?
        if let cname = pages.cname, !cname.isEmpty { address = URL(string: "https://\(cname)/") }
        else { address = pages.htmlUrl }
        if let found = address {
            siteAddress = found.absoluteString.hasSuffix("/") ? found : found.appendingPathComponent("")
        }
    }

    private func publish() async {
        guard let client = account.client else { return }
        isPublishing = true
        errorMessage = nil
        do {
            try await client.publish(
                [file.path: text],
                expected: [file.path: baseSHA],
                message: commitMessage,
                to: repo,
                branch: branch
            )
            DraftStore.discard(repo: repo, branch: branch, path: file.path)
            original = text
            if let newSHA = try await client.currentBlobSHA(of: repo, path: file.path, branch: branch) {
                baseSHA = newSHA
            }
            showPublish = false
            statusMessage = "Published. Your website updates in a minute or two."
            onPublished()
        } catch {
            showPublish = false
            errorMessage = error.localizedDescription
        }
        isPublishing = false
    }
}
