//
//  ChangeView.swift
//  Page Workshop
//
//  // REM: His ask 2026-11-30: "why arnt 'newest change' tappable or clickable?" — Newest Change
//  // REM: on the Overview opens this screen in one tap (his one-tap rule): the whole message,
//  // REM: who and when, and every page the change touched. Tapping a page opens it in the
//  // REM: editor, one more tap. A removed page has nothing to open, so it is shown, not a button.
//

import SwiftUI

struct ChangeView: View {
    @Environment(AccountModel.self) private var account
    let commit: GitHubCommit
    /// True when the path is in the site's current file list, so the editor can open it.
    let canOpen: (String) -> Bool
    let open: (String) -> Void

    var body: some View {
        Form {
            Section("Change") {
                Text(commit.commit.message)
                    .textSelection(.enabled)
                LabeledContent("By", value: commit.commit.author.name)
                LabeledContent("When", value: commit.commit.author.date.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Commit") {
                    Text(commit.shortSHA).monospaced()
                }
            }

            Section(pagesHeader) {
                ForEach(files) { file in
                    if file.status != "removed" && canOpen(file.filename) {
                        Button {
                            open(file.filename)
                        } label: {
                            row(for: file)
                        }
                        .accessibilityLabel("Open \(file.name)")
                    } else {
                        row(for: file)
                            .accessibilityLabel("\(file.name), \(statusText(file.status))")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Newest Change")
        .gitHubLink(.commit(commit.sha, repo: account.repositoryName))
    }

    private var files: [GitHubChangedFile] { commit.files ?? [] }

    private var pagesHeader: String {
        switch files.count {
        case 0: "No pages changed"
        case 1: "1 page changed"
        default: "\(files.count) pages changed"
        }
    }

    private func row(for file: GitHubChangedFile) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(file.filename)
                    if let old = file.previousFilename {
                        Text("was \(old)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: statusSymbol(file.status))
            }
            Spacer()
            Text(statusText(file.status))
                .foregroundStyle(.secondary)
            if file.additions + file.deletions > 0 {
                Text("+\(file.additions) −\(file.deletions)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func statusText(_ status: String) -> String {
        switch status {
        case "added": "Added"
        case "removed": "Removed"
        case "renamed": "Renamed"
        case "copied": "Copied"
        default: "Edited"
        }
    }

    private func statusSymbol(_ status: String) -> String {
        switch status {
        case "added": "plus.circle"
        case "removed": "minus.circle"
        case "renamed": "arrow.right.circle"
        default: "pencil.circle"
        }
    }
}
