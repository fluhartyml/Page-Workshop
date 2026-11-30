//
//  BlogModel.swift
//  Page Workshop
//
//  // REM: His ask 2026-11-30: "a normalized way to interact and edit / maintain a blog such as the
//  // REM: one already started on my portfolio", following how iWeb blogging worked.
//  // REM: Claude + Grok call (his "this is your guys project"): work WITH the site as it is today.
//  // REM: The blog hub (blog.html) lists sections as tab links; each section page (blog-*.html)
//  // REM: holds one hand-built card per entry; each entry is its own page under posts/<folder>/.
//  // REM: The app reads those, and New Entry writes the entry page AND its card in one commit —
//  // REM: the index iWeb made for you, without restructuring his live site. Old links never move.
//

import Foundation

struct BlogSection: Identifiable, Hashable {
    /// The section page, e.g. blog-claude.html.
    let path: String
    let title: String
    let subtitle: String
    var id: String { path }
}

struct BlogEntry: Identifiable, Hashable {
    /// The entry page, from the card's link, relative to the site root.
    let path: String
    let title: String
    let meta: String
    let summary: String
    let thumbnail: String?
    var id: String { path }
}

/// What New Entry collects.
struct BlogDraft {
    var title = ""
    var date = Date()
    /// Optional words after the date on the meta line, e.g. "Production Release".
    var note = ""
    var summary = ""
    /// Body text; a blank line starts a new paragraph.
    var body = ""
    /// JPEG data for the entry's photo, or nil to use the site's placeholder.
    var photo: Data?
}

enum BlogError: LocalizedError {
    case noTemplate
    case noCardSpot(String)
    case alreadyExists(String)
    case cardNotFound(String)

    var errorDescription: String? {
        switch self {
        case .noTemplate:
            "There's no existing entry page to copy the look from, so a new entry can't be made yet."
        case .noCardSpot(let page):
            "\(page) doesn't have the section header the app looks for, so the entry's card can't be added. Nothing was published."
        case .alreadyExists(let path):
            "An entry already exists at \(path). Change the title and try again."
        case .cardNotFound(let page):
            "This entry's card wasn't found on \(page). Nothing was changed."
        }
    }
}

enum BlogFormat {

    // MARK: Reading

    /// Sections from the blog hub's tab links, in hub order.
    static func sections(fromHub html: String) -> [BlogSection] {
        let pattern = #"<a\s+href="(blog-[^"]+\.html)"\s+class="tab-link">\s*<div class="tab-title">(.*?)</div>\s*(?:<div class="tab-description">(.*?)</div>)?"#
        return matches(pattern, in: html).map {
            BlogSection(path: $0[1], title: unescape($0[2]), subtitle: unescape($0[3]))
        }
    }

    /// Entry cards on a section page, in page order (newest first, as the page shows them).
    static func entries(fromSection html: String) -> [BlogEntry] {
        let pattern = #"<a\s+href="([^"]+)"\s+class="post-preview">([\s\S]*?)</a>"#
        return matches(pattern, in: html).map { card in
            let inner = card[2]
            return BlogEntry(
                path: card[1],
                title: unescape(first(#"<h2>([\s\S]*?)</h2>"#, in: inner) ?? card[1]),
                meta: unescape(first(#"<div class="meta">([\s\S]*?)</div>"#, in: inner) ?? ""),
                summary: unescape(first(#"<p class="intro">([\s\S]*?)</p>"#, in: inner) ?? ""),
                thumbnail: first(#"<img\s+src="([^"]+)""#, in: inner)
            )
        }
    }

    /// The folder new entries of a section go in: the folder its newest entry uses, else
    /// posts/<name>, where blog-announcements.html gives posts/announcements.
    static func folder(for section: BlogSection, entries: [BlogEntry]) -> String {
        if let newest = entries.first {
            return (newest.path as NSString).deletingLastPathComponent
        }
        let name = ((section.path as NSString).deletingPathExtension)
            .replacingOccurrences(of: "blog-", with: "")
        return "posts/\(name)"
    }

    /// A URL-safe file name from a title: lowercase words joined by hyphens.
    static func slug(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let words = folded.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let joined = words.prefix(8).joined(separator: "-")
        return joined.isEmpty ? "entry" : joined
    }

    // MARK: Writing

    static func metaLine(for draft: BlogDraft) -> String {
        let date = draft.date.formatted(.dateTime.month(.wide).day().year())
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? date : "\(date) • \(note)"
    }

    /// The card that goes on the section page.
    static func card(for draft: BlogDraft, entryPath: String, imagePath: String) -> String {
        let title = escape(draft.title)
        return """
            <!-- \(title) -->
                    <a href="\(entryPath)" class="post-preview">
                        <div class="post-thumbnail">
                            <img src="\(imagePath)" alt="\(title)">
                        </div>
                        <div class="post-content">
                            <h2>\(title)</h2>
                            <div class="meta">\(escape(metaLine(for: draft)))</div>
                            <p class="intro">\(escape(draft.summary))</p>
                        </div>
                    </a>

        """
    }

    /// Puts the card first on the section page (newest first), right under the page header,
    /// and removes the "No posts yet." line if it is there.
    static func insert(card: String, intoSection html: String, sectionPath: String) throws -> String {
        var page = html.replacingOccurrences(
            of: #"\s*<p class="intro">No posts yet.</p>"#, with: "", options: .regularExpression
        )
        // The header's own closing </div>: the first </div> after its subtitle.
        let header = #"<div class="page-header">[\s\S]*?</p>\s*</div>"#
        guard let range = page.range(of: header, options: .regularExpression) else {
            throw BlogError.noCardSpot(sectionPath)
        }
        page.insert(contentsOf: "\n\n            " + card.trimmingCharacters(in: .whitespacesAndNewlines), at: range.upperBound)
        return page
    }

    /// Removes an entry's card (and the comment line right above it) from the section page.
    static func remove(entryPath: String, fromSection html: String, sectionPath: String) throws -> String {
        let link = NSRegularExpression.escapedPattern(for: entryPath)
        let pattern = #"(?:[ \t]*<!--[^\n]*-->\s*)?[ \t]*<a\s+href=""# + link + #""\s+class="post-preview">[\s\S]*?</a>\s*"#
        guard let range = html.range(of: pattern, options: .regularExpression) else {
            throw BlogError.cardNotFound(sectionPath)
        }
        var page = html
        page.removeSubrange(range)
        return page
    }

    /// A new entry page, made by copying an existing entry page's look (head, styles, header,
    /// nav, footer) and replacing the title, description, back link and article.
    static func entryPage(
        for draft: BlogDraft, template: String, section: BlogSection, depth: Int, imagePath: String
    ) throws -> String {
        guard let articleRange = template.range(of: #"<article>[\s\S]*</article>"#, options: .regularExpression) else {
            throw BlogError.noTemplate
        }
        let up = String(repeating: "../", count: depth)
        let title = escape(draft.title)
        let paragraphs = draft.body
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { "                <p>\(escape($0).replacingOccurrences(of: "\n", with: "<br>\n"))</p>" }
            .joined(separator: "\n\n")

        let article = """
        <article>
                        <img src="\(up)\(imagePath)" alt="\(title)" style="width: 100%; max-width: 500px; display: block; margin: 0 auto 2rem auto; border-radius: 12px;">

                        <h1>\(title)</h1>
                        <div class="meta">\(escape(metaLine(for: draft)))</div>

        \(paragraphs)

                    </article>
        """

        var page = template
        page.replaceSubrange(articleRange, with: article)
        page = replacing(#"<title>[\s\S]*?</title>"#, in: page) { old in
            // Keep the site's " - Name" suffix if the template had one.
            let suffix = old.range(of: " - ").map { String(old[$0.lowerBound...]).replacingOccurrences(of: "</title>", with: "") } ?? ""
            return "<title>\(title)\(suffix)</title>"
        }
        page = replacing(#"<meta name="description" content="[^"]*">"#, in: page) { _ in
            #"<meta name="description" content="\#(escape(draft.summary))">"#
        }
        page = replacing(#"<a href="[^"]*" class="back-link">[^<]*</a>"#, in: page) { _ in
            #"<a href="\#(up)\#(section.path)" class="back-link">← \#(escape(section.title))</a>"#
        }
        return page
    }

    // MARK: Text helpers

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in
                let r = match.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        matches(pattern, in: text).first.map { $0[1] }
    }

    private static func replacing(_ pattern: String, in text: String, with make: (String) -> String) -> String {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return text }
        var out = text
        out.replaceSubrange(range, with: make(String(text[range])))
        return out
    }
}
