//
//  WorkspaceView.swift
//  Page Workshop
//
//  // REM: Sidebar app, not document-based (design notes 2026-11-29): the site's sections on the
//  // REM: left, the chosen page on the right. Overview is the status screen from build 2.
//  // REM: Sections are added only when they work — no placeholders (his rule).
//

import SwiftUI

struct WorkspaceView: View {
    @Environment(AccountModel.self) private var account
    @State private var files = SiteFilesModel()
    @State private var selection: Selection? = .overview
    @State private var filter = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// iPhone (and a narrow iPad): the sidebar is a screen of its own, so it carries the window's
    /// buttons too. On iPad and Mac it sits beside the open screen, which already has them.
    private var sidebarIsOwnScreen: Bool { sizeClass == .compact }

    enum Selection: Hashable {
        case overview
        case blog
        case support
        case wikis
        case file(GitHubTreeEntry)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    Label("Overview", systemImage: "house")
                        .tag(Selection.overview)
                        .accessibilityLabel("Overview")
                    // REM: Blog shows only when the site has a blog hub (no placeholders, his rule).
                    if files.all.contains(where: { $0.path == BlogView.hubPath }) {
                        Label("Blog", systemImage: "text.book.closed")
                            .tag(Selection.blog)
                            .accessibilityLabel("Blog")
                    }
                    if files.all.contains(where: { $0.path == SupportFormat.indexPath }) {
                        Label("Support", systemImage: "questionmark.circle")
                            .tag(Selection.support)
                            .accessibilityLabel("Support")
                    }
                    // REM: Wikis belong to the account's repositories, not to this website.
                    Label("Wikis", systemImage: "books.vertical")
                        .tag(Selection.wikis)
                        .accessibilityLabel("Wikis")
                }
                if files.isLoading && files.all.isEmpty {
                    ProgressView("Loading pages…")
                }
                if let message = files.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                ForEach(files.grouped(matching: filter), id: \.folder) { group in
                    Section(group.folder) {
                        ForEach(group.files) { entry in
                            Label(entry.name, systemImage: icon(for: entry))
                                .tag(Selection.file(entry))
                                .accessibilityLabel(entry.name)
                        }
                    }
                }
            }
            .searchable(text: $filter, prompt: "Find a page")
            .navigationTitle(siteName)
            // REM: Grok's audit a4f1266: on iPhone Refresh was only on the detail screen, so the
            // REM: sidebar's page list had none. It is added here only when the sidebar is its own
            // REM: screen, so iPad and Mac still show ONE Refresh (his "not two, one").
            .toolbar {
                if sidebarIsOwnScreen {
                    ToolbarItem { refreshButton }
                }
            }
            .gitHubLink(.branch(account.repositoryName, account.branchName), isShown: sidebarIsOwnScreen)
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 220, ideal: 280)
            #endif
        } detail: {
            NavigationStack {
                switch selection {
                case .file(let entry):
                    PageEditorView(file: entry, files: files.all) {
                        Task { await reload() }
                    }
                    .id(entry.path)
                case .support:
                    SupportView(files: files.all, openPage: open, refreshCount: refreshCount) {
                        Task { await reload() }
                    }
                case .wikis:
                    WikisView(refreshCount: refreshCount)
                case .blog:
                    BlogView(files: files.all, openPage: open, refreshCount: refreshCount) {
                        Task { await reload() }
                    }
                default:
                    SiteHomeView(
                        canOpen: { path in files.all.contains { $0.path == path } },
                        openPage: open,
                        refreshCount: refreshCount
                    )
                }
            }
            // REM: ONE refresh button for the whole window (his word 2026-12-01: "not two, one" —
            // REM: there had been three: sidebar, Overview, Wikis). It reloads the sidebar's pages
            // REM: AND whatever is open. HIG Toolbars: "Make sure the meaning of each control is
            // REM: clear. Don't make people guess or experiment." Common actions go in the main
            // REM: toolbar, so it lives on the detail side, not in the sidebar.
            .toolbar {
                ToolbarItem { refreshButton }
            }
        }
        .task { await reload() }
    }

    private var refreshButton: some View {
        Button {
            Task { await refreshAll() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(files.isLoading)
        .accessibilityLabel("Refresh")
    }

    /// Bumped by the Refresh button; the open screen reloads when it changes.
    @State private var refreshCount = 0

    private func refreshAll() async {
        refreshCount += 1
        await reload()
    }

    /// Opens the page at this path in the editor, if the site has it.
    private func open(_ path: String) {
        if let entry = files.all.first(where: { $0.path == path }) {
            selection = .file(entry)
        }
    }

    private var siteName: String {
        account.repositoryName.map { $0.components(separatedBy: "/").last ?? $0 } ?? "Website"
    }

    private func reload() async {
        guard let client = account.client,
              let repo = account.repositoryName,
              let branch = account.branchName else { return }
        await files.load(client: client, repo: repo, branch: branch)
        // Keep the open page pointing at its newest version after a publish.
        if case .file(let open) = selection,
           let fresh = files.all.first(where: { $0.path == open.path }), fresh != open {
            selection = .file(fresh)
        }
    }

    private func icon(for entry: GitHubTreeEntry) -> String {
        switch (entry.path as NSString).pathExtension.lowercased() {
        case "html", "htm": "doc.richtext"
        case "md", "markdown": "doc.plaintext"
        case "yml", "yaml", "json", "xml": "gearshape"
        case "css": "paintbrush"
        case "js": "curlybraces"
        default: "doc"
        }
    }
}
