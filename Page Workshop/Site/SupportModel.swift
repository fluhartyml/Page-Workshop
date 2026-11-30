//
//  SupportModel.swift
//  Page Workshop
//
//  // REM: Job inventory 5–6 (reference_page_workshop_job_inventory): make support/{app}.html and
//  // REM: keep support/index.html right — the App Store list holds only live apps, alphabetical,
//  // REM: and a separate "Beta testing on TestFlight" list carries a Join link per app.
//  // REM: Claude + Grok call: read the site as it is; a new page copies an existing support
//  // REM: page's look (its <head> and styles) and is written for a user, not an engineer.
//  // REM: Old root {app}-support.html pages are listed, opened and never moved.
//

import Foundation

struct SupportApp: Identifiable, Hashable {
    let name: String
    /// The support page, relative to the site root (resolved from the index's link).
    let path: String
    /// TestFlight join link, for beta apps.
    let joinLink: String?
    var id: String { path }
}

struct SupportIndex {
    var live: [SupportApp]
    var beta: [SupportApp]
    /// The contact email the index already gives, reused on new pages.
    var email: String?
}

/// What New Support Page collects.
struct SupportDraft {
    enum Listing: String, CaseIterable, Identifiable {
        case appStore = "On the App Store"
        case beta = "Beta on TestFlight"
        case unlisted = "Not listed"
        var id: String { rawValue }
    }

    var name = ""
    var subtitle = ""
    var listing: Listing = .beta
    /// App Store link (live) or TestFlight join link (beta).
    var storeLink = ""
    var sourceLink = ""
    var whatItDoes = ""
    var gettingStarted = ""
    var problems = ""
    var credits = ""
    /// PNG data for the app icon, or nil for no icon.
    var icon: Data?
}

enum SupportError: LocalizedError {
    case noIndex
    case noTemplate
    case alreadyExists(String)
    case listNotFound(String)

    var errorDescription: String? {
        switch self {
        case .noIndex: "This website has no support/index.html, so there's nothing to add the app to."
        case .noTemplate: "There's no existing support page to copy the look from."
        case .alreadyExists(let path): "A support page already exists at \(path). Open it from the list instead."
        case .listNotFound(let what): "The support index doesn't have the \(what) list the app looks for. Nothing was published."
        }
    }
}

enum SupportFormat {

    static let folder = "support"
    static let indexPath = "support/index.html"

    // MARK: Reading

    static func index(from html: String) -> SupportIndex {
        let lists = matches(#"<ul class="apps">([\s\S]*?)</ul>"#, in: html).map { $0[1] }
        // The beta list is the one after the "Beta" heading; the first list is the App Store list.
        let betaStart = html.range(of: #"<h2>[^<]*Beta[^<]*</h2>"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
        var live: [SupportApp] = []
        var beta: [SupportApp] = []
        for list in lists {
            let apps = items(in: list)
            if let betaStart, let at = html.range(of: list)?.lowerBound, at > betaStart {
                beta += apps
            } else {
                live += apps
            }
        }
        let email = matches(#"href="mailto:([^"]+)""#, in: html).first?[1]
        return SupportIndex(live: live, beta: beta, email: email)
    }

    private static func items(in list: String) -> [SupportApp] {
        matches(#"<li>\s*<a href="([^"]+)">([\s\S]*?)</a>(?:\s*<a class="join" href="([^"]+)")?"#, in: list).map {
            SupportApp(name: unescape($0[2]), path: resolve($0[1]), joinLink: $0[3].isEmpty ? nil : $0[3])
        }
    }

    /// A link on support/index.html, made relative to the site root ("../x.html" → "x.html").
    static func resolve(_ href: String) -> String {
        var parts = folder.split(separator: "/").map(String.init)
        for piece in href.split(separator: "/").map(String.init) {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(piece) }
        }
        return parts.joined(separator: "/")
    }

    /// support/{app}.html: lowercase letters and digits only, the site's standard.
    static func pageName(for name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let kept = folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let slug = String(String.UnicodeScalarView(kept))
        return slug.isEmpty ? "app" : slug
    }

    // MARK: Index edits

    /// Adds the app to the right list in alphabetical order.
    static func add(_ draft: SupportDraft, pagePath: String, toIndex html: String) throws -> String {
        let href = (pagePath as NSString).lastPathComponent
        let name = escape(draft.name)
        switch draft.listing {
        case .unlisted:
            return html
        case .appStore:
            return try insert(#"<li><a href="\#(href)">\#(name)</a></li>"#, sortKey: draft.name, list: .live, in: html)
        case .beta:
            let join = escape(draft.storeLink)
            let item = #"<li><a href="\#(href)">\#(name)</a><a class="join" href="\#(join)">Join the \#(name) beta on TestFlight</a></li>"#
            return try insert(item, sortKey: draft.name, list: .beta, in: html)
        }
    }

    /// Moves a beta app up to the App Store list (it went live): its Join link goes away.
    static func markLive(_ app: SupportApp, in html: String) throws -> String {
        var page = try remove(app, from: html)
        let href = relativeHref(for: app.path)
        page = try insert(#"<li><a href="\#(href)">\#(escape(app.name))</a></li>"#, sortKey: app.name, list: .live, in: page)
        return page
    }

    /// Takes an app off the index (its page stays on the site).
    static func remove(_ app: SupportApp, from html: String) throws -> String {
        let href = NSRegularExpression.escapedPattern(for: relativeHref(for: app.path))
        let pattern = #"[ \t]*<li>\s*<a href=""# + href + #"">[\s\S]*?</li>[ \t]*\n?"#
        guard let range = html.range(of: pattern, options: .regularExpression) else {
            throw SupportError.listNotFound(app.name)
        }
        var page = html
        page.removeSubrange(range)
        return page
    }

    private enum List { case live, beta }

    private static func insert(_ item: String, sortKey: String, list: List, in html: String) throws -> String {
        let listPattern = #"<ul class="apps">([\s\S]*?)</ul>"#
        let betaStart = html.range(of: #"<h2>[^<]*Beta[^<]*</h2>"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
        let regex = try NSRegularExpression(pattern: listPattern)
        let ns = html as NSString
        let all = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        let target = all.first { match in
            guard let r = Range(match.range, in: html) else { return false }
            switch list {
            case .live: return betaStart == nil || r.lowerBound < betaStart!
            case .beta: return betaStart != nil && r.lowerBound > betaStart!
            }
        }
        guard let target, let body = Range(target.range(at: 1), in: html) else {
            throw SupportError.listNotFound(list == .live ? "App Store" : "TestFlight beta")
        }
        // Find the first existing item that sorts after the new one; insert before it.
        let lines = html[body].components(separatedBy: "\n")
        var out: [String] = []
        var placed = false
        let indent = lines.first { $0.contains("<li>") }.map { String($0.prefix { $0 == " " || $0 == "\t" }) } ?? "    "
        for line in lines {
            if !placed, line.contains("<li>"),
               let name = items(in: line).first?.name,
               name.localizedStandardCompare(sortKey) == .orderedDescending {
                out.append(indent + item)
                placed = true
            }
            out.append(line)
        }
        if !placed {
            // After the last item, keeping the closing line's indentation.
            let lastItem = out.lastIndex { $0.contains("<li>") } ?? -1
            out.insert(indent + item, at: lastItem + 1 > 0 ? lastItem + 1 : max(out.count - 1, 0))
        }
        var page = html
        page.replaceSubrange(body, with: out.joined(separator: "\n"))
        return page
    }

    private static func relativeHref(for path: String) -> String {
        path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : "../" + path
    }

    // MARK: New page

    /// A new support page: the template's <head> (styles) with a fresh title and description,
    /// and a body in the site's support-page pattern.
    static func page(for draft: SupportDraft, template: String, iconPath: String?, email: String?) throws -> String {
        guard let headRange = template.range(of: #"<head>[\s\S]*?</head>"#, options: .regularExpression) else {
            throw SupportError.noTemplate
        }
        var head = String(template[headRange])
        let name = escape(draft.name)
        head = replacing(#"<title>[\s\S]*?</title>"#, in: head) { _ in "<title>\(name) Support</title>" }
        head = replacing(#"<meta name="description" content="[^"]*">"#, in: head) { _ in
            #"<meta name="description" content="Support for \#(name): \#(escape(draft.subtitle))">"#
        }
        // Drop the template's own notes about itself.
        head = head.replacingOccurrences(of: #"\s*<!--[\s\S]*?-->"#, with: "", options: .regularExpression)

        let footer = first(#"(<div class="footer">[\s\S]*?</div>)"#, in: template)
            .map { $0.replacingOccurrences(of: #"<br>[\s\S]*?(?=\s*</div>)"#, with: "", options: .regularExpression) }
            ?? #"<div class="footer"></div>"#

        var sections: [(id: String, title: String, text: String)] = []
        if !draft.whatItDoes.isBlank { sections.append(("what", "What it does", draft.whatItDoes)) }
        if !draft.gettingStarted.isBlank { sections.append(("start", "Getting started", draft.gettingStarted)) }
        if !draft.problems.isBlank { sections.append(("problems", "Common problems", draft.problems)) }
        if !draft.credits.isBlank { sections.append(("credits", "Credits", draft.credits)) }

        var body: [String] = []
        if let iconPath {
            body.append("""
            <div class="hero">
                <img src="../\(iconPath)" alt="\(name) app icon">
                <div>
                    <h1>\(name)</h1>
                    <p class="subtitle">\(escape(draft.subtitle))</p>
                </div>
            </div>
            """)
        } else {
            body.append("<h1>\(name)</h1>\n<p class=\"subtitle\">\(escape(draft.subtitle))</p>")
        }

        var links: [String] = []
        let store = draft.storeLink.trimmingCharacters(in: .whitespaces)
        if !store.isEmpty {
            switch draft.listing {
            case .appStore: links.append(#"    <a class="secondary-link" href="\#(escape(store))">Download on the App Store</a>"#)
            case .beta: links.append(#"    <a class="secondary-link" href="\#(escape(store))">Join the Beta on TestFlight</a>"#)
            case .unlisted: break
            }
        }
        let source = draft.sourceLink.trimmingCharacters(in: .whitespaces)
        if !source.isEmpty { links.append(#"    <a class="secondary-link" href="\#(escape(source))">Source on GitHub</a>"#) }
        links.append(##"    <a class="secondary-link" href="#help">Need help?</a>"##)
        body.append("<p>\n" + links.joined(separator: "\n") + "\n</p>")

        let toc = (sections.map { ##"<a href="#\##($0.id)">\##($0.title)</a>"## } + [##"<a href="#help">Need help?</a>"##])
            .joined(separator: " ·\n")
        body.append("<p class=\"toc\"><strong>On this page:</strong>\n\(toc)</p>")

        for section in sections {
            var block = "<h2 id=\"\(section.id)\">\(section.title)</h2>\n" + blocks(from: section.text)
            if section.id == "credits" {
                // REM: His rule (every_app_credits_others_code_and_disclaims_ownership): credits carry
                // REM: the line that the app's copyright claims none of the listed work.
                block += "\n<p>This app's copyright claims none of the work listed above; each belongs to its authors.</p>"
            }
            body.append(block)
        }

        var help = "<h2 id=\"help\">Need help?</h2>\n<p>"
        if let email {
            help += #"Email <a href="mailto:\#(email)">\#(email)</a> with the app's name, what happened, the device you're on, and its system version."#
        } else {
            help += "Include the app's name, what happened, the device you're on, and its system version."
        }
        help += "</p>"
        body.append(help)
        body.append(footer)

        return """
        <!DOCTYPE html>
        <html lang="en">
        \(head)
        <body>
        <div class="container">

        \(body.joined(separator: "\n\n"))

        </div>
        </body>
        </html>

        """
    }

    /// Plain text to HTML: a blank line starts a new paragraph; lines starting "- " become a list.
    static func blocks(from text: String) -> String {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { chunk in
                let lines = chunk.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                if lines.allSatisfy({ $0.hasPrefix("- ") }) {
                    let items = lines.map { "    <li>\(escape(String($0.dropFirst(2))))</li>" }
                    return "<ul>\n" + items.joined(separator: "\n") + "\n</ul>"
                }
                return "<p>" + lines.map(escape).joined(separator: "<br>\n") + "</p>"
            }
            .joined(separator: "\n")
    }

    // MARK: Text helpers (same rules as the blog's)

    static func escape(_ text: String) -> String { BlogFormat.escape(text) }
    static func unescape(_ text: String) -> String { BlogFormat.unescape(text) }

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

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
