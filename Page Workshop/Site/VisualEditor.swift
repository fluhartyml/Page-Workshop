//
//  VisualEditor.swift
//  Page Workshop
//
//  // REM: His ask 2026-11-30: "can this have a code tab and a wysisyg?" → Code · Visual · Preview,
//  // REM: a segmented control (HIG: "switch between closely related subviews"), his "yes build it".
//  // REM:
//  // REM: Visual edits ONLY the page's <body>. The front matter, <head> and every {% include %} line
//  // REM: come back exactly as written: includes are shown between comment markers, locked, and put
//  // REM: back as their original line. Trade-off told to him before building: the browser rewrites
//  // REM: the body's spacing and quote style, so a commit can show more changed lines than he touched.
//  // REM: The site's own scripts are OFF while editing, so nothing they add at runtime gets saved.
//

import Foundation
import WebKit

@Observable
final class VisualEditor {
    let page: WebPage

    private var frontMatter = ""
    private var beforeBody = ""
    private var afterBody = ""
    private var includes: [String] = []
    private var lastBody = ""
    private(set) var isReady = false
    var errorMessage: String?

    init() {
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        page = WebPage(configuration: configuration)
    }

    /// Loads `source` for editing. Returns false when the page has no <body> to edit.
    func load(_ source: String, renderer: PreviewRenderer, baseURL: URL) async -> Bool {
        isReady = false
        errorMessage = nil
        let rest = PreviewRenderer.stripFrontMatter(source)
        frontMatter = String(source.dropLast(rest.count))

        guard let open = rest.firstMatch(of: /<body[^>]*>/.ignoresCase()),
              let close = rest.ranges(of: /<\/body\s*>/.ignoresCase()).last,
              open.range.upperBound <= close.lowerBound else {
            errorMessage = "Visual editing needs a page with a <body> section. Use Code for this file."
            return false
        }
        beforeBody = String(rest[..<open.range.upperBound])
        afterBody = String(rest[close.lowerBound...])

        let rendered = await renderer.renderForEditing(rest)
        includes = rendered.includes

        do {
            for try await _ in page.load(html: rendered.html, baseURL: baseURL) {}
            _ = try await page.callJavaScript(Self.setupScript)
            lastBody = try await currentBody()
            isReady = true
        } catch {
            errorMessage = "The visual editor couldn't open this page. \(error.localizedDescription)"
            return false
        }
        return true
    }

    /// The page source with the visual edits applied, or nil if nothing changed.
    func editedSource() async throws -> String? {
        guard isReady else { return nil }
        let body = try await currentBody()
        guard body != lastBody else { return nil }
        let restored = PreviewRenderer.restoreIncludes(in: body, originals: includes)
        // Fail safe: if any include couldn't be put back as its line, write nothing.
        guard !restored.contains("pw-include:") else {
            throw VisualEditError.includeMoved
        }
        lastBody = body
        return frontMatter + beforeBody + restored + afterBody
    }

    // MARK: Formatting

    func bold() async { await run("document.execCommand('bold')") }
    func italic() async { await run("document.execCommand('italic')") }
    func heading() async { await run("document.execCommand('formatBlock', false, 'h2')") }
    func paragraph() async { await run("document.execCommand('formatBlock', false, 'p')") }
    func link(_ url: String) async {
        _ = try? await page.callJavaScript(
            "document.execCommand('createLink', false, url)", arguments: ["url": url]
        )
    }

    private func run(_ script: String) async {
        _ = try? await page.callJavaScript(script)
    }

    private func currentBody() async throws -> String {
        (try await page.callJavaScript("return document.body.innerHTML") as? String) ?? ""
    }

    /// Makes the body editable and locks everything between include markers.
    private static let setupScript = """
    document.body.contentEditable = 'true';
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_COMMENT);
    const comments = [];
    while (walker.nextNode()) comments.push(walker.currentNode);
    let open = null;
    for (const c of comments) {
        if (/^pw-include:\\d+$/.test(c.data)) { open = c; continue; }
        if (open && /^\\/pw-include:\\d+$/.test(c.data)) {
            for (let n = open.nextSibling; n && n !== c; n = n.nextSibling) {
                if (n.nodeType === 1) n.contentEditable = 'false';
            }
            open = null;
        }
    }
    return true;
    """
}

enum VisualEditError: LocalizedError {
    case includeMoved
    var errorDescription: String? {
        "A shared section (header, nav or footer) was moved in the visual editor, so the change can't be saved safely. Nothing was changed. Use Code for this edit."
    }
}
