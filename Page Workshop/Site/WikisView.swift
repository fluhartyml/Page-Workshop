//
//  WikisView.swift
//  Page Workshop
//
//  // REM: Step 1 of wiki editing: which wikis this token can change. A row opens that wiki (step 2). Like the website picker
//  // REM: (his word 2026-11-30: "only show websites it has write permission on"), only wikis on
//  // REM: repos the token can write to are listed. Nothing here writes to GitHub.
//  // REM: Editing pages comes next (Claude + Grok's call, his word 2026-11-30: "this is your guys project").
//

import SwiftUI

struct WikisView: View {
    @Environment(AccountModel.self) private var account
    /// The window's one Refresh button bumps this; a change checks the wikis again.
    var refreshCount = 0
    @State private var wikis: [(repo: GitHubRepository, access: WikiAccess)] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                ProgressView("Checking your wikis…")
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            section("You can edit", .editable, footer: nil)
            section("No pages yet", .noPagesYet,
                    footer: "GitHub makes a wiki only when its first page is saved. Open the repository on GitHub, choose Wiki, and save a first page.")
            section("You can read but not change", .readOnly,
                    footer: "Your token can change these repositories but not their wikis.")
            if !isLoading && errorMessage == nil && wikis.isEmpty {
                Text("None of the repositories your token can change has a wiki turned on.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Wikis")
        .gitHubLink(.repositories(account.user?.login))
        // REM: No refresh button of its own — the window has one (his word 2026-12-01).
        .task(id: refreshCount) { await load() }
    }

    private func rowLabel(_ repo: GitHubRepository) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(repo.name)
            if let description = repo.description, !description.isEmpty {
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func section(_ title: String, _ access: WikiAccess, footer: String?) -> some View {
        let rows = wikis.filter { $0.access == access }
        if !rows.isEmpty {
            Section {
                ForEach(rows, id: \.repo.id) { row in
                    // REM: Only a wiki that can be edited opens; the others have nothing to edit yet.
                    if access == .editable {
                        NavigationLink {
                            WikiView(repo: row.repo, refreshCount: refreshCount)
                        } label: {
                            rowLabel(row.repo)
                        }
                    } else {
                        rowLabel(row.repo)
                    }
                }
            } header: {
                Text("\(title) (\(rows.count))")
            } footer: {
                if let footer { Text(footer) }
            }
        }
    }

    private func load() async {
        guard let client = account.client else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let candidates = try await client.repositories()
                .filter { $0.hasWiki && ($0.permissions?.push ?? true) }
            var found: [(GitHubRepository, WikiAccess)] = []
            // REM: Eight at a time so a long repository list doesn't flood github.com.
            for start in stride(from: 0, to: candidates.count, by: 8) {
                let batch = candidates[start..<min(start + 8, candidates.count)]
                try await withThrowingTaskGroup(of: (GitHubRepository, WikiAccess?).self) { group in
                    for repo in batch {
                        group.addTask {
                            let access = try await client.wikiAccess(of: repo.fullName)
                            // A wiki with no pages yet counts only if the token can write the repo.
                            if access == .noPagesYet, try await !client.canWrite(to: repo.fullName) {
                                return (repo, nil)
                            }
                            return (repo, access)
                        }
                    }
                    for try await (repo, access) in group {
                        if let access { found.append((repo, access)) }
                    }
                }
            }
            wikis = found
                .sorted { $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
                .map { (repo: $0.0, access: $0.1) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
