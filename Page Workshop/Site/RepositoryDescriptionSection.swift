//
//  RepositoryDescriptionSection.swift
//  Page Workshop
//
//  // REM: His word 2026-12-01: "yes add description editing" (after "can i edit the description?"
//  // REM: about the second line under each wiki). The description is the repository's "About" text
//  // REM: on GitHub. It edits in place on the website's Overview and at the top of a wiki's page
//  // REM: list — one tap from where he saw it (his one-tap rule).
//  // REM: GitHub allows the change only with Administration: Read and write on the token; without
//  // REM: it, the alert says exactly that instead of a raw 403.
//

import SwiftUI

struct RepositoryDescriptionSection: View {
    @Environment(AccountModel.self) private var account
    /// "owner/name"
    let repo: String
    /// The description as last read from GitHub; nil until it has been read.
    let saved: String?
    /// Called with the description GitHub now has, after a save.
    var onSaved: (String) -> Void = { _ in }

    @State private var text = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var lastSaved: String?

    private var current: String { lastSaved ?? saved ?? "" }
    private var hasChanges: Bool { saved != nil && text != current }

    var body: some View {
        Section {
            TextField("Describe this repository", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .disabled(saved == nil || isSaving)
                .accessibilityLabel("Description")
            Button {
                Task { await save() }
            } label: {
                if isSaving { ProgressView() } else { Text("Save Description") }
            }
            .disabled(!hasChanges || isSaving)
            .keyboardShortcut("s", modifiers: .command)
            .accessibilityLabel("Save description")
        } header: {
            Text("Description")
        } footer: {
            Text("Shown under the repository's name on GitHub and in Page Workshop's lists.")
        }
        .onAppear { text = current }
        .onChange(of: saved) { _, new in
            lastSaved = nil
            text = new ?? ""
        }
        .alert("Description Not Saved", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() async {
        guard let client = account.client else { return }
        isSaving = true
        defer { isSaving = false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let updated = try await client.setDescription(trimmed, of: repo)
            let now = updated.description ?? ""
            lastSaved = now
            text = now
            onSaved(now)
        } catch GitHubError.http(403, _), GitHubError.http(404, _) {
            errorMessage = "Your GitHub token isn't allowed to change this repository's settings. On GitHub, edit the token and set Administration to Read and write, then save again."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
