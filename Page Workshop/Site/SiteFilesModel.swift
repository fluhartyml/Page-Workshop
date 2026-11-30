//
//  SiteFilesModel.swift
//  Page Workshop
//
//  // REM: The site's editable files, read from the chosen branch. Only text a person edits is
//  // REM: listed (pages, posts, config); images and other media get their own tools later.
//

import Foundation
import Observation

@Observable
final class SiteFilesModel {
    private(set) var all: [GitHubTreeEntry] = []
    private(set) var isLoading = false
    var errorMessage: String?

    static let editableExtensions: Set<String> = ["html", "htm", "md", "markdown", "yml", "yaml", "txt", "css", "js", "xml", "json"]

    var editable: [GitHubTreeEntry] {
        all.filter { entry in
            let ext = (entry.path as NSString).pathExtension.lowercased()
            return Self.editableExtensions.contains(ext) || entry.name == "CNAME"
        }
    }

    /// Editable files grouped by folder, top level first, folders in alphabetical order.
    func grouped(matching filter: String) -> [(folder: String, files: [GitHubTreeEntry])] {
        let matching = filter.isEmpty ? editable : editable.filter {
            $0.path.localizedCaseInsensitiveContains(filter)
        }
        let groups = Dictionary(grouping: matching, by: \.folder)
        return groups.keys
            .sorted { lhs, rhs in
                if lhs == "Top Level" { return true }
                if rhs == "Top Level" { return false }
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
            .map { ($0, groups[$0]!.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
    }

    func load(client: GitHubClient, repo: String, branch: String) async {
        isLoading = true
        errorMessage = nil
        do {
            all = try await client.files(of: repo, branch: branch)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
