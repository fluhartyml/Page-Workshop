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
            // Block moving runs in its own script world: the site's scripts stay off, ours still runs.
            _ = try await page.callJavaScript(Self.blocksScript, contentWorld: .defaultClient)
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

    // MARK: Moving blocks
    // REM: His word 2026-11-30: "visual does not edit like what you see is what you get because the
    // REM: elebents are not moveable" · "this is your guys project" → Claude + Grok's call: blocks
    // REM: move by drag-to-reorder within the page's flow, never free x/y placement (the site is
    // REM: responsive; absolute positions would break it on a phone). Locked header/nav/footer never move.
    // REM: The handle, drop line and outline live OUTSIDE <body>, so they are never saved into the page.

    enum MoveResult { case moved, noBlock, atEdge }

    /// Moves the block holding the cursor up (-1) or down (+1) past its neighbor.
    /// REM: Grok's audit 2275225: a move that can't happen must say why, never fail silently.
    @discardableResult
    func moveBlock(_ direction: Int) async -> MoveResult {
        let result = try? await page.callJavaScript(
            "return window.__pwMove ? window.__pwMove(dir) : 'noblock'",
            arguments: ["dir": direction],
            contentWorld: .defaultClient
        )
        switch result as? String {
        case "moved": return .moved
        case "edge": return .atEdge
        default: return .noBlock
        }
    }

    private static let blocksScript = """
    if (window.__pwBlocks) return true;
    window.__pwBlocks = true;
    const root = document.documentElement;
    // REM: Grok's audit 2275225: system blue for light, dark and Increase Contrast; 44 pt touch target (HIG).
    const style = document.createElement('style');
    style.textContent = `:root{--pw-tint:#007AFF}
    @media (prefers-color-scheme: dark){:root{--pw-tint:#0A84FF}}
    @media (prefers-contrast: more){:root{--pw-tint:#0040DD}}
    @media (prefers-color-scheme: dark) and (prefers-contrast: more){:root{--pw-tint:#409CFF}}`;
    root.appendChild(style);
    const make = css => { const d = document.createElement('div'); d.style.cssText = css; d.contentEditable = 'false'; root.appendChild(d); return d; };
    const outline = make('position:fixed;display:none;z-index:2147483645;border:2px dashed var(--pw-tint);border-radius:6px;pointer-events:none');
    const line = make('position:fixed;display:none;z-index:2147483646;height:4px;border-radius:2px;background:var(--pw-tint);pointer-events:none');
    const handle = make('position:fixed;display:none;z-index:2147483647;width:44px;height:44px;border-radius:10px;background:var(--pw-tint);color:#fff;font:24px -apple-system;line-height:44px;text-align:center;cursor:grab;user-select:none;-webkit-user-select:none;touch-action:none;box-shadow:0 1px 4px rgba(0,0,0,.45)');
    handle.textContent = '\\u2807\\u2807';
    handle.title = 'Drag to move this block';
    handle.setAttribute('role', 'button');
    handle.setAttribute('aria-label', 'Move block');

    const blockish = el => {
        if (!(el instanceof HTMLElement)) return false;
        if (['IMG', 'VIDEO', 'IFRAME'].includes(el.tagName)) return true;
        const s = getComputedStyle(el);
        return s.display !== 'inline' && s.display !== 'contents' && s.display !== 'none' && s.position !== 'fixed';
    };
    const movable = el => !!el && el !== document.body && document.body.contains(el) && el.isContentEditable
        && !!el.parentElement && (el.parentElement === document.body || el.parentElement.isContentEditable) && blockish(el);
    const blockAt = node => {
        let el = node && node.nodeType === 1 ? node : (node ? node.parentElement : null);
        while (el && el !== document.body) { if (movable(el)) return el; el = el.parentElement; }
        return null;
    };

    let current = null, dragging = null, drop = null;
    const show = (box, r) => { box.style.left = r.left + 'px'; box.style.top = r.top + 'px'; box.style.width = r.width + 'px'; box.style.height = r.height + 'px'; box.style.display = 'block'; };
    const place = el => {
        const r = el.getBoundingClientRect();
        let x = r.left - 50; if (x < 4) x = r.left + 4;
        handle.style.left = x + 'px'; handle.style.top = Math.max(4, r.top) + 'px'; handle.style.display = 'block';
    };
    document.addEventListener('mousemove', e => {
        if (dragging || e.target === handle) return;
        if (current) {
            const r = current.getBoundingClientRect();
            // Heading left toward the handle: keep the same block instead of picking its container.
            if (e.clientX < r.left + 2 && e.clientX >= r.left - 56 && e.clientY >= r.top - 6 && e.clientY <= r.top + 50) return;
        }
        const el = blockAt(e.target);
        if (el) { current = el; place(el); }
    }, true);
    document.addEventListener('scroll', () => { if (current && !dragging) place(current); }, true);
    // REM: Grok's audit 2275225: iPhone and iPad have no hover. Tapping into a block (or moving the
    // REM: caret there with the keyboard) shows its handle, and it stays until another block is chosen.
    document.addEventListener('selectionchange', () => {
        if (dragging) return;
        const sel = getSelection();
        const el = sel && sel.rangeCount ? blockAt(sel.anchorNode) : null;
        if (el) { current = el; place(el); }
    });

    const end = () => {
        dragging = null; drop = null;
        line.style.display = 'none'; outline.style.display = 'none'; handle.style.cursor = 'grab';
        if (current && document.body.contains(current)) place(current);
    };
    handle.addEventListener('pointerdown', e => {
        if (!current) return;
        e.preventDefault();
        dragging = current;
        handle.setPointerCapture(e.pointerId);
        handle.style.cursor = 'grabbing';
        show(outline, dragging.getBoundingClientRect());
    });
    handle.addEventListener('pointermove', e => {
        if (!dragging) return;
        handle.style.left = (e.clientX - 22) + 'px'; handle.style.top = (e.clientY - 22) + 'px';
        if (e.clientY < 50) window.scrollBy(0, -18);
        if (e.clientY > window.innerHeight - 50) window.scrollBy(0, 18);
        show(outline, dragging.getBoundingClientRect());
        handle.style.display = 'none';
        let t = blockAt(document.elementFromPoint(e.clientX, e.clientY));
        handle.style.display = 'block';
        if (t && (t === dragging || dragging.contains(t))) t = null;
        if (!t) { drop = null; line.style.display = 'none'; return; }
        const r = t.getBoundingClientRect();
        const after = e.clientY > r.top + r.height / 2;
        drop = { t, after };
        line.style.left = r.left + 'px'; line.style.width = r.width + 'px';
        line.style.top = ((after ? r.bottom : r.top) - 2) + 'px'; line.style.display = 'block';
    });
    handle.addEventListener('pointerup', () => {
        if (dragging && drop) { if (drop.after) drop.t.after(dragging); else drop.t.before(dragging); }
        end();
    });
    handle.addEventListener('pointercancel', end);

    window.__pwMove = dir => {
        const sel = getSelection();
        const el = (sel && sel.rangeCount ? blockAt(sel.anchorNode) : null) || (current && document.body.contains(current) ? current : null);
        if (!el) return 'noblock';
        const s = dir < 0 ? el.previousElementSibling : el.nextElementSibling;
        if (!s || !movable(s)) return 'edge';
        if (dir < 0) s.before(el); else s.after(el);
        el.scrollIntoView({ block: 'nearest' });
        current = el; place(el);
        return 'moved';
    };
    return true;
    """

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
