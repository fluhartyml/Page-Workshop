//
//  PreviewRenderer.swift
//  Page Workshop
//
//  // REM: GitHub Pages runs Jekyll, so a page's shared header, nav and footer come from
//  // REM: {% include name.html %} lines and only appear after GitHub builds the site. To preview a
//  // REM: page as it will look, fill those includes in from the site's _includes folder and drop
//  // REM: the front matter block. Anything else Jekyll would do is left as written.
//  // REM: Gotcha kept from the design notes: pages keep their empty --- front matter, or Jekyll
//  // REM: stops processing includes and the header and footer vanish on the live site.
//

import Foundation

struct PreviewRenderer {
    let client: GitHubClient
    let repo: String
    /// Every file on the branch, to find _includes by name.
    let files: [GitHubTreeEntry]

    private static let includePattern = /\{%-?\s*include\s+([^\s%]+)[^%]*-?%\}/

    func render(_ source: String) async -> String {
        var html = Self.stripFrontMatter(source)
        var cache: [String: String] = [:]
        // Includes can include other includes; three levels is plenty and stops loops.
        for _ in 0..<3 {
            let matches = html.matches(of: Self.includePattern)
            guard !matches.isEmpty else { break }
            for match in matches.reversed() {
                let name = String(match.output.1)
                let replacement: String
                if let cached = cache[name] {
                    replacement = cached
                } else {
                    replacement = await includeText(named: name) ?? ""
                    cache[name] = replacement
                }
                html.replaceSubrange(match.range, with: replacement)
            }
        }
        return html
    }

    private func includeText(named name: String) async -> String? {
        guard let entry = files.first(where: { $0.path == "_includes/\(name)" }) else { return nil }
        return try? await client.text(of: repo, blobSHA: entry.sha)
    }

    static func stripFrontMatter(_ text: String) -> String {
        guard text.hasPrefix("---") else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return text
        }
        return lines[(end + 1)...].joined(separator: "\n")
    }
}
