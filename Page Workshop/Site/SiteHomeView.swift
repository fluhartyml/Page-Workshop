//
//  SiteHomeView.swift
//  Page Workshop
//
//  // REM: First screen after sign-in: what's live right now — the site address, the GitHub Pages
//  // REM: build status, and the newest commit on the chosen branch. Every value is read from GitHub.
//

import SwiftUI

struct SiteHomeView: View {
    @Environment(AccountModel.self) private var account
    /// Whether the editor can open this path (it is in the site's file list).
    var canOpen: (String) -> Bool = { _ in false }
    /// Opens the page at this path in the editor.
    var openPage: (String) -> Void = { _ in }
    /// The window's one Refresh button bumps this; a change reloads this screen.
    var refreshCount = 0

    @State private var pages: GitHubPages?
    @State private var pagesChecked = false
    @State private var build: GitHubPagesBuild?
    @State private var commit: GitHubCommit?
    /// The repository's description as GitHub has it; nil until read.
    @State private var repoDescription: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Website") {
                LabeledContent("Repository", value: account.repositoryName ?? "")
                LabeledContent("Branch", value: account.branchName ?? "")
                if let address = siteAddress {
                    LabeledContent("Address") {
                        Link(address.absoluteString, destination: address)
                    }
                } else if pagesChecked {
                    LabeledContent("Address", value: "GitHub Pages is off for this repository")
                }
            }

            if let repo = account.repositoryName {
                RepositoryDescriptionSection(repo: repo, saved: repoDescription) { repoDescription = $0 }
            }

            Section("Publishing") {
                if let build {
                    LabeledContent("Last Publish") {
                        Label(buildStatusText(build.status), systemImage: buildStatusSymbol(build.status))
                            .foregroundStyle(build.status == "errored" ? .red : .primary)
                    }
                    if let updated = build.updatedAt {
                        LabeledContent("Updated", value: updated.formatted(date: .abbreviated, time: .shortened))
                    }
                } else if pagesChecked {
                    Text("No publish history yet.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Newest Change") {
                if let commit {
                    // REM: One tap opens the change and the pages it touched (his ask 11-30).
                    NavigationLink {
                        ChangeView(commit: commit, canOpen: canOpen, open: openPage)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(commit.title)
                            if let count = commit.files?.count {
                                Text(count == 1 ? "1 page changed" : "\(count) pages changed")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityLabel("Newest change")
                    LabeledContent("By", value: commit.commit.author.name)
                    LabeledContent("When", value: commit.commit.author.date.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Commit") {
                        Text(commit.shortSHA).monospaced()
                    }
                } else if isLoading {
                    ProgressView()
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            Section("Account") {
                if let user = account.user {
                    LabeledContent("Signed In As", value: user.login)
                }
                // REM: Grok's audit: give it a shortcut. Not Shift-Command-W (Grok's example): that is
                // REM: the standard Close Window/Close All. Command-O is the standard "Open…", and
                // REM: choosing the website to work on is opening it. Sign Out gets none: the
                // REM: obvious ones (Shift-Command-Q, Option-Shift-Command-Q) are the Mac's own Log Out.
                Button("Choose a Different Website") { account.changeSite() }
                    .keyboardShortcut("o", modifiers: .command)
                    .accessibilityLabel("Change website")
                Button("Sign Out", role: .destructive) { account.signOut() }
                    .accessibilityLabel("Sign out")
            }

            Section {
                Text(versionLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Version")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(account.repositoryName.map { $0.components(separatedBy: "/").last ?? $0 } ?? "Website")
        // REM: No refresh button of its own — the window has one (his word 2026-12-01).
        .task(id: refreshCount) { await load() }
        .refreshable { await load() }
        .gitHubLink(.branch(account.repositoryName, account.branchName))
    }

    private var siteAddress: URL? {
        if let cname = pages?.cname, !cname.isEmpty { return URL(string: "https://\(cname)") }
        return pages?.htmlUrl
    }

    private var versionLine: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Page Workshop \(version) · Build \(BuildStamp.number) · \(BuildStamp.commit)"
    }

    private func load() async {
        guard let client = account.client,
              let repo = account.repositoryName,
              let branch = account.branchName else { return }
        isLoading = true
        errorMessage = nil
        do {
            async let pagesInfo = client.pages(of: repo)
            async let buildInfo = client.latestPagesBuild(of: repo)
            async let commitInfo = client.latestCommit(of: repo, branch: branch)
            async let repoInfo = client.repository(repo)
            commit = try await commitInfo
            repoDescription = try await repoInfo.description ?? ""
            pages = try await pagesInfo
            build = pages == nil ? nil : try await buildInfo
            pagesChecked = true
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func buildStatusText(_ status: String) -> String {
        switch status {
        case "built": "Live"
        case "building", "queued": "Publishing now"
        case "errored": "Failed"
        default: status.capitalized
        }
    }

    private func buildStatusSymbol(_ status: String) -> String {
        switch status {
        case "built": "checkmark.circle"
        case "building", "queued": "clock"
        case "errored": "xmark.octagon"
        default: "questionmark.circle"
        }
    }
}
