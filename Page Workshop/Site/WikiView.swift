//
//  WikiView.swift
//  Page Workshop
//
//  // REM: Step 2 of wiki editing (his word 2026-12-01: "go ahead with making the wikis clickable").
//  // REM: Wikis → a wiki → its pages → one page in the editor → Publish saves it to the wiki as one
//  // REM: commit. One tap per level (his 11-28 rule: a row opens the screen its label names).
//

import SwiftUI
import WebKit

struct WikiView: View {
    @Environment(AccountModel.self) private var account
    let repo: GitHubRepository
    var refreshCount = 0

    @State private var wiki: WikiSnapshot?
    /// The repository's description as GitHub has it; nil until read.
    @State private var repoDescription: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading && wiki == nil {
                ProgressView("Opening the wiki…")
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            RepositoryDescriptionSection(repo: repo.fullName, saved: repoDescription) { repoDescription = $0 }
            if let wiki {
                Section("Pages (\(wiki.pages.count))") {
                    ForEach(wiki.pages) { page in
                        NavigationLink {
                            WikiPageEditorView(page: page, wiki: wiki, refreshCount: refreshCount) { await load() }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title)
                                Text(page.path)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .navigationTitle("\(repo.name) Wiki")
        .gitHubLink(.wiki(repo.fullName))
        .task(id: refreshCount) { await load() }
    }

    private func load() async {
        guard let client = account.client else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let fresh = client.repository(repo.fullName)
            wiki = try await client.openWiki(repo.fullName)
            repoDescription = try await fresh.description ?? ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct WikiPageEditorView: View {
    @Environment(AccountModel.self) private var account
    @Environment(\.horizontalSizeClass) private var sizeClass
    let page: WikiPage
    let wiki: WikiSnapshot
    /// The window's one Refresh button bumps this.
    var refreshCount = 0
    /// Called after a save so the page list reads the wiki's new commit.
    var onSaved: () async -> Void = {}

    @State private var current: WikiSnapshot?
    @State private var currentPage: WikiPage?
    @State private var text = ""
    @State private var original = ""
    @State private var mode: Mode = .code
    @State private var preview = WebPage()
    @State private var commitMessage = ""
    @State private var showPublish = false
    @State private var isPublishing = false
    @State private var showUndoConfirm = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var draftSaveFailed = false
    @State private var showReloadConfirm = false
    @Environment(\.windowRefresh) private var windowRefresh

    // REM: Wiki pages are Markdown (or another wiki markup), not HTML, so there's no Rich view here —
    // REM: only views that work (his no-placeholders rule). Preview is GitHub's own rendering.
    enum Mode: String, CaseIterable, Identifiable {
        case code = "Code", preview = "Preview"
        var id: Self { self }
    }

    private var hasChanges: Bool { text != original }
    private var sideBySide: Bool { sizeClass != .compact }
    private var draftRepo: String { "\(wiki.repo).wiki" }
    private var showsEditor: Bool { !page.isMarkdown || mode == .code }
    private var showsPreview: Bool { page.isMarkdown && (sideBySide || mode != .code) }

    var body: some View {
        // REM: Same as the page editor (Grok's audit): errors are a standard alert, status a plain Label.
        VStack(spacing: 0) {
            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle")
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // REM: Crash 2026-12-01 (page editor, build 33): WebKit stops the app when a WebPage goes
            // REM: into a new WebView while an old one still shows it. The preview's WebView is made
            // REM: once and only shown or hidden, never rebuilt when the view switches.
            HStack(spacing: 0) {
                if showsEditor {
                    editor
                    if showsPreview { Divider() }
                }
                previewView
                    .frame(maxWidth: showsPreview ? .infinity : 0)
                    .opacity(showsPreview ? 1 : 0)
                    .allowsHitTesting(showsPreview)
                    .accessibilityHidden(!showsPreview)
            }
        }
        // REM: Code · Preview shows only in compact width; it sits under the title so the page
        // REM: name stays visible (Grok's audit on the page editor's picker).
        .safeAreaBar(edge: .top, spacing: 0) {
            if page.isMarkdown && !sideBySide {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel("View")
                .padding(.horizontal)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(page.title)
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
        .gitHubLink(.wikiPage(page.path, repo: wiki.repo))
        .sheet(isPresented: $showPublish) { publishSheet }
        .task { open() }
        // REM: His word 2026-12-01: "it needs to refresh when pressed". Refresh always reads the
        // REM: page again from GitHub. With unsaved changes it asks first, because reloading throws
        // REM: them away (Grok's rule: never silently reload an editor over a draft).
        .onChange(of: windowRefresh?.count) {
            if hasChanges { showReloadConfirm = true } else { Task { await reloadFromGitHub() } }
        }
        .confirmationDialog("Reload \(page.title) from GitHub?", isPresented: $showReloadConfirm, titleVisibility: .visible) {
            Button("Reload", role: .destructive) { Task { await reloadFromGitHub() } }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Your unsaved changes to this page are thrown away.")
        }
        .onChange(of: text) { _, newValue in saveDraft(newValue) }
    }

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

    private var previewView: some View {
        WebView(preview)
            .accessibilityLabel("Preview")
            .task(id: text) {
                try? await Task.sleep(for: .milliseconds(600))
                await refreshPreview()
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button(role: .destructive) {
                showUndoConfirm = true
            } label: {
                Label("Undo All Changes", systemImage: "arrow.uturn.backward")
            }
            .disabled(!hasChanges)
            .keyboardShortcut("z", modifiers: [.command, .option])
            .accessibilityLabel("Undo changes")
            .confirmationDialog("Undo all changes to \(page.title)?", isPresented: $showUndoConfirm, titleVisibility: .visible) {
                Button("Undo All Changes", role: .destructive) { undoAll() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your unsaved changes are thrown away. The wiki isn't touched.")
            }

            Button {
                commitMessage = "Update \(page.title)"
                showPublish = true
            } label: {
                Label("Publish", systemImage: "paperplane")
            }
            .disabled(!hasChanges || isPublishing)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Publish")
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
                    Text("Publishing saves \(page.title) to the \(wiki.repo) wiki. It shows on GitHub right away.")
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

    // MARK: Work

    private func open() {
        guard current == nil else { return }
        current = wiki
        currentPage = page
        original = wiki.text(of: page)
        if let draft = DraftStore.load(repo: draftRepo, branch: wiki.ref, path: page.path),
           draft.baseSHA == page.sha, draft.text != original {
            text = draft.text
            statusMessage = "Your unsaved changes from \(draft.saved.formatted(date: .abbreviated, time: .shortened)) are back."
        } else {
            text = original
        }
    }

    private func reloadFromGitHub() async {
        guard !isPublishing, let client = account.client, let current else { return }
        do {
            let fresh = try await client.openWiki(current.repo)
            guard let freshPage = fresh.pages.first(where: { $0.path == (currentPage ?? page).path }) else {
                errorMessage = "This page isn't in the wiki anymore."
                return
            }
            DraftStore.discard(repo: draftRepo, branch: current.ref, path: freshPage.path)
            self.current = fresh
            self.currentPage = freshPage
            original = fresh.text(of: freshPage)
            text = original
            statusMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveDraft(_ value: String) {
        guard let currentPage, let current else { return }
        if value == original {
            DraftStore.discard(repo: draftRepo, branch: current.ref, path: currentPage.path)
        } else {
            do {
                try DraftStore.save(Draft(text: value, baseSHA: currentPage.sha, saved: .now),
                                    repo: draftRepo, branch: current.ref, path: currentPage.path)
                draftSaveFailed = false
            } catch {
                if !draftSaveFailed { errorMessage = DraftStore.failureMessage(error) }
                draftSaveFailed = true
            }
        }
    }

    private func undoAll() {
        text = original
    }

    private func refreshPreview() async {
        guard page.isMarkdown, let client = account.client else { return }
        let body = (try? await client.renderMarkdown(text, context: wiki.repo)) ?? ""
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        body { font: -apple-system-body; font-family: -apple-system, sans-serif; max-width: 860px;
               margin: 0 auto; padding: 16px 20px; line-height: 1.5; }
        pre, code { font-family: ui-monospace, monospace; }
        pre { padding: 12px; overflow: auto; background: color-mix(in srgb, currentColor 8%, transparent); border-radius: 6px; }
        img { max-width: 100%; }
        table { border-collapse: collapse; } td, th { border: 1px solid color-mix(in srgb, currentColor 25%, transparent); padding: 4px 8px; }
        </style></head><body>\(body)</body></html>
        """
        preview.load(html: html, baseURL: URL(string: "https://github.com/\(wiki.repo)/wiki/")!)
    }

    private func publish() async {
        guard let client = account.client, let current, let currentPage else { return }
        isPublishing = true
        errorMessage = nil
        defer { isPublishing = false }
        let login = account.user?.login ?? "page-workshop"
        let email = account.user?.id.map { "\($0)+\(login)@users.noreply.github.com" }
            ?? "\(login)@users.noreply.github.com"
        do {
            try await client.saveWikiPage(currentPage, text: text, message: commitMessage, in: current,
                                          author: account.user?.name ?? login, email: email)
        } catch {
            showPublish = false
            errorMessage = error.localizedDescription
            return
        }
        DraftStore.discard(repo: draftRepo, branch: current.ref, path: currentPage.path)
        original = text
        showPublish = false
        statusMessage = "Published to the wiki."
        // Read the wiki again so the next save builds on this one.
        do {
            let fresh = try await client.openWiki(current.repo)
            self.current = fresh
            self.currentPage = fresh.pages.first { $0.path == currentPage.path } ?? currentPage
        } catch {
            errorMessage = "Published, but the wiki couldn't be read again. Go back and open the page again before your next change."
        }
        await onSaved()
    }
}
