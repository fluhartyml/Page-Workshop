//
//  SitePickerView.swift
//  Page Workshop
//
//  // REM: The user picks the website repository and its branch. Only repositories the token can
//  // REM: push to are listed, since publishing needs write access.
//

import SwiftUI

struct SitePickerView: View {
    @Environment(AccountModel.self) private var account

    @State private var repositories: [GitHubRepository] = []
    @State private var branches: [GitHubBranch] = []
    @State private var selectedRepository: GitHubRepository?
    @State private var selectedBranch: String?
    @State private var filter = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var filtered: [GitHubRepository] {
        guard !filter.isEmpty else { return repositories }
        return repositories.filter { $0.fullName.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        Form {
            Section {
                Text("Choose the repository your website is published from.")
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("Try Again") { Task { await loadRepositories() } }
                        .accessibilityLabel("Try again")
                }
            }

            Section("Repository") {
                if isLoading && repositories.isEmpty {
                    ProgressView("Loading your repositories…")
                } else {
                    TextField("Filter", text: $filter)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Filter")
                    ForEach(filtered) { repo in
                        Button {
                            select(repo)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(repo.fullName)
                                        .foregroundStyle(.primary)
                                    if let description = repo.description, !description.isEmpty {
                                        Text(description)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                if selectedRepository == repo {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(repo.name)
                        .accessibilityAddTraits(selectedRepository == repo ? .isSelected : [])
                    }
                }
            }

            if selectedRepository != nil {
                Section("Branch") {
                    if branches.isEmpty {
                        ProgressView()
                    } else {
                        Picker("Branch", selection: $selectedBranch) {
                            ForEach(branches) { branch in
                                Text(branch.name).tag(Optional(branch.name))
                            }
                        }
                        .accessibilityLabel("Branch")
                    }
                }

                Section {
                    Button("Use This Website") {
                        guard let repo = selectedRepository, let branch = selectedBranch else { return }
                        account.choose(repository: repo.fullName, branch: branch)
                    }
                    .disabled(selectedBranch == nil)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Use website")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Choose Your Website")
        .task { await loadRepositories() }
    }

    private func loadRepositories() async {
        guard let client = account.client else { return }
        isLoading = true
        errorMessage = nil
        do {
            repositories = try await client.repositories()
            if let saved = account.repositoryName,
               let match = repositories.first(where: { $0.fullName == saved }) {
                select(match)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func select(_ repo: GitHubRepository) {
        selectedRepository = repo
        branches = []
        selectedBranch = nil
        Task {
            guard let client = account.client else { return }
            do {
                let loaded = try await client.branches(of: repo.fullName)
                guard selectedRepository == repo else { return }
                branches = loaded
                let saved = account.repositoryName == repo.fullName ? account.branchName : nil
                selectedBranch = saved.flatMap { name in loaded.first { $0.name == name }?.name }
                    ?? loaded.first { $0.name == repo.defaultBranch }?.name
                    ?? loaded.first?.name
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
