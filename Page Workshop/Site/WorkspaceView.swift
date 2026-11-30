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

    enum Selection: Hashable {
        case overview
        case file(GitHubTreeEntry)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    Label("Overview", systemImage: "house")
                        .tag(Selection.overview)
                        .accessibilityLabel("Overview")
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
            .toolbar {
                ToolbarItem {
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("Reload Pages", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .accessibilityLabel("Reload pages")
                }
            }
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
                default:
                    SiteHomeView(
                        canOpen: { path in files.all.contains { $0.path == path } },
                        openPage: { path in
                            if let entry = files.all.first(where: { $0.path == path }) {
                                selection = .file(entry)
                            }
                        }
                    )
                }
            }
        }
        .task { await reload() }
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
