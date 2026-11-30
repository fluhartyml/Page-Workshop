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
        await render(Self.stripFrontMatter(source), markTopLevel: false).html
    }

    /// For Visual editing: the page with each top-level include wrapped in comment markers
    /// (`<!--pw-include:N-->…<!--/pw-include:N-->`), and the original include lines by N, so the
    /// edited page can be turned back into source with every include line exactly as written.
    // REM: Comments, not wrapper elements — an include can sit in <head>, where a <div> is invalid.
    func renderForEditing(_ html: String) async -> (html: String, includes: [String]) {
        await render(html, markTopLevel: true)
    }

    private func render(_ start: String, markTopLevel: Bool) async -> (html: String, includes: [String]) {
        var html = start
        var cache: [String: String] = [:]
        var originals: [String] = []
        // Includes can include other includes; three levels is plenty and stops loops.
        for level in 0..<3 {
            let matches = html.matches(of: Self.includePattern)
            guard !matches.isEmpty else { break }
            if markTopLevel && level == 0 {
                originals = matches.map { String(html[$0.range]) }
            }
            for (index, match) in matches.enumerated().reversed() {
                let name = String(match.output.1)
                let text: String
                if let cached = cache[name] {
                    text = cached
                } else {
                    text = await includeText(named: name) ?? ""
                    cache[name] = text
                }
                let replacement = (markTopLevel && level == 0)
                    ? "<!--pw-include:\(index)-->\(text)<!--/pw-include:\(index)-->"
                    : text
                html.replaceSubrange(match.range, with: replacement)
            }
        }
        return (html, originals)
    }

    /// Puts each marked include back as its original line.
    static func restoreIncludes(in html: String, originals: [String]) -> String {
        var result = html
        for (index, original) in originals.enumerated() {
            let pattern = try! Regex("<!--pw-include:\(index)-->[\\s\\S]*?<!--/pw-include:\(index)-->")
            result = result.replacing(pattern, with: { _ in original })
        }
        return result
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
