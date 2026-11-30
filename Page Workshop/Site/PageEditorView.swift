//
//  PageEditorView.swift
//  Page Workshop
//
//  // REM: Edit one file, preview it, publish it as one commit.
//  // REM: Side-by-side editor and preview on iPad and Mac; a switch between them on iPhone
//  // REM: (design notes 2026-11-29). Every control has a visible button — no overflow menus, nothing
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
    @State private var showPreview = false
    @State private var page = WebPage()
    @State private var commitMessage = ""
    @State private var isPublishing = false
    @State private var showPublish = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var hasChanges: Bool { text != original }
    private var sideBySide: Bool { sizeClass != .compact }

    var body: some View {
        VStack(spacing: 0) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.08))
            }
            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle")
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.green.opacity(0.08))
            }

            if isLoading {
                ProgressView("Opening \(file.name)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sideBySide {
                HStack(spacing: 0) {
                    editor
                    if showPreview {
                        Divider()
                        preview
                    }
                }
            } else {
                if showPreview { preview } else { editor }
            }
        }
        .navigationTitle(file.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .sheet(isPresented: $showPublish) { publishSheet }
        .task(id: file.path) { await open() }
        .onChange(of: text) { _, newValue in saveDraft(newValue) }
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
            .task(id: showPreview) { await refreshPreview() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                showPreview.toggle()
            } label: {
                Label(showPreview ? "Hide Preview" : "Show Preview",
                      systemImage: showPreview ? "eye.slash" : "eye")
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .accessibilityLabel(showPreview ? "Hide preview" : "Show preview")

            Button(role: .destructive) {
                text = original
                DraftStore.discard(repo: repo, branch: branch, path: file.path)
            } label: {
                Label("Undo All Changes", systemImage: "arrow.uturn.backward")
            }
            .disabled(!hasChanges)
            .accessibilityLabel("Undo changes")

            Button {
                commitMessage = "Update \(file.path)"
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
        .frame(minWidth: 420, minHeight: 260)
    }

    // MARK: Work

    private var repo: String { account.repositoryName ?? "" }
    private var branch: String { account.branchName ?? "" }

    private func open() async {
        guard let client = account.client else { return }
        isLoading = true
        errorMessage = nil
        statusMessage = nil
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
        if showPreview { await refreshPreview() }
    }

    private func saveDraft(_ value: String) {
        guard !isLoading else { return }
        if value == original {
            DraftStore.discard(repo: repo, branch: branch, path: file.path)
        } else {
            DraftStore.save(Draft(text: value, baseSHA: baseSHA, saved: .now),
                            repo: repo, branch: branch, path: file.path)
        }
    }

    private func refreshPreview() async {
        guard showPreview, let client = account.client else { return }
        let renderer = PreviewRenderer(client: client, repo: repo, files: files)
        let html = await renderer.render(text)
        let base = siteBaseURL.appendingPathComponent((file.path as NSString).deletingLastPathComponent + "/")
        page.load(html: html, baseURL: base)
    }

    /// Where the live site is, so the preview can load its images and links.
    private var siteBaseURL: URL {
        let owner = repo.split(separator: "/").first.map(String.init) ?? ""
        return URL(string: "https://\(owner).github.io/")!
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
