//
//  GitHubClient+Wiki.swift
//  Page Workshop
//
//  // REM: Wikis (his word 2026-11-30: "each repo has a wiki"; wiki editing is in the plan after the
//  // REM: page editor). A wiki is its own git repo, <repo>.wiki.git, which the REST API cannot reach,
//  // REM: so the app talks git's smart HTTP protocol to github.com directly.
//  // REM: GitHub's docs do not say whether a fine-grained token may push to a wiki (checked
//  // REM: 2026-12-01). So this file only ASKS, and writes nothing: the receive-pack advertisement is
//  // REM: served only to a token allowed to push, the same no-write probe idea as canWrite(to:).
//

import Foundation

nonisolated enum WikiAccess: Hashable, Sendable {
    /// The wiki has pages and this token may push to it.
    case editable
    /// Wiki is on, but nobody has made its first page, so its git repo doesn't exist yet.
    /// GitHub creates it only when the first page is saved on github.com.
    case noPagesYet
    /// The wiki exists, but this token can't write to it.
    case readOnly
}

extension GitHubClient {

    private static let gitHost = URL(string: "https://github.com")!

    /// What this token can do with `repo`'s wiki. Writes nothing.
    func wikiAccess(of repo: String) async throws -> WikiAccess {
        let status = try await wikiAdvertisement(of: repo, service: "git-receive-pack")
        switch status {
        case 200:
            return .editable
        case 401, 403:
            return .readOnly
        case 404:
            // REM: 404 means either "no wiki repo yet" or "no access at all". Reading tells them
            // REM: apart: a wiki that can be read exists, so a refused push means read-only.
            switch try await wikiAdvertisement(of: repo, service: "git-upload-pack") {
            case 200: return .readOnly
            case 401, 403, 404: return .noPagesYet
            case let other: throw GitHubError.http(other, nil)
            }
        default:
            // REM: Grok's audit: a 429 (too many requests) or 5xx is GitHub having trouble, not an
            // REM: answer about the wiki. Say so instead of filing the wiki under the wrong heading.
            throw GitHubError.http(status, nil)
        }
    }

    /// The HTTP status GitHub gives for a wiki's ref advertisement.
    private func wikiAdvertisement(of repo: String, service: String) async throws -> Int {
        var components = URLComponents(
            url: Self.gitHost.appendingPathComponent("\(repo).wiki.git/info/refs"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "service", value: service)]
        var request = URLRequest(url: components.url!)
        // REM: git over HTTPS takes a token as Basic auth with the name x-access-token.
        let credential = Data("x-access-token:\(token)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        request.setValue("git/2.0 (Page Workshop)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.noResponse }
        return http.statusCode
    }
}

// MARK: - Reading and saving pages
// REM: Step 2 of wiki editing (his word 2026-12-01: "go ahead with making the wikis clickable").
// REM: Open = fetch the newest commit only (depth 1) and read its tree. Save = push ONE commit that
// REM: changes one page. The push names the commit we opened, so if someone saved the wiki in
// REM: between, GitHub refuses it and nothing is lost (same rule as the website editor).

/// A wiki as it was when opened: its newest commit and every object in that commit.
nonisolated struct WikiSnapshot: Sendable {
    let repo: String
    let ref: String
    let head: String
    let objects: [String: GitObject]
    let pages: [WikiPage]

    func text(of page: WikiPage) -> String {
        objects[page.sha].map { String(decoding: $0.data, as: UTF8.self) } ?? ""
    }
}

nonisolated struct WikiPage: Sendable, Hashable, Identifiable {
    /// Path inside the wiki, like "Home.md" or "Guides/Setup.md".
    let path: String
    let sha: String
    var id: String { path }

    /// Name as GitHub shows it: no extension, dashes as spaces.
    var title: String {
        let file = (path as NSString).lastPathComponent
        return (file as NSString).deletingPathExtension.replacingOccurrences(of: "-", with: " ")
    }

    var isMarkdown: Bool { ["md", "markdown", "mdown", "mkdn", "mkd"].contains(fileExtension) }
    var fileExtension: String { (path as NSString).pathExtension.lowercased() }

    // REM: The page formats GitHub wikis render (GitHub Docs, "About wikis" → markup languages).
    static let pageExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkdn", "mkd", "mediawiki", "wiki", "textile",
        "rdoc", "org", "creole", "asciidoc", "adoc", "rst", "pod",
    ]
}

nonisolated enum WikiSaveError: LocalizedError {
    case changedOnGitHub
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .changedOnGitHub:
            "This wiki was changed on GitHub after you opened it. Nothing was saved. Open the page again to get the newest version, then make your edit again."
        case .refused(let reason):
            "GitHub didn't save the page (\(reason))."
        }
    }
}

extension GitHubClient {

    func openWiki(_ repo: String) async throws -> WikiSnapshot {
        let base = Self.gitHost.appendingPathComponent("\(repo).wiki.git")
        // 1. Which commit is newest, and on which branch.
        var request = gitRequest(base.appendingPathComponent("info/refs"))
        request.url = URL(string: request.url!.absoluteString + "?service=git-upload-pack")
        let (refData, refResponse) = try await session.data(for: request)
        try check(refResponse)
        let lines = PktLine.read(refData).lines.compactMap { $0 }
        var ref = "refs/heads/master"
        var head: String?
        for line in lines where !line.hasPrefix("#") {
            let parts = line.split(separator: "\0", maxSplits: 1)
            let fields = parts[0].trimmingCharacters(in: .newlines).split(separator: " ")
            guard fields.count == 2 else { continue }
            if fields[1] == "HEAD" {
                head = String(fields[0])
                if parts.count > 1, let symref = parts[1].split(separator: " ").first(where: { $0.hasPrefix("symref=HEAD:") }) {
                    ref = String(symref.dropFirst("symref=HEAD:".count))
                }
            }
        }
        guard let head else { throw GitWireError.badResponse("no HEAD") }

        // 2. That commit's objects, newest only.
        var fetch = gitRequest(base.appendingPathComponent("git-upload-pack"))
        fetch.httpMethod = "POST"
        fetch.setValue("application/x-git-upload-pack-request", forHTTPHeaderField: "Content-Type")
        fetch.httpBody = PktLine.line("want \(head) no-progress\n") + PktLine.line("deepen 1\n")
            + PktLine.flush + PktLine.line("done\n")
        let (packReply, packResponse) = try await session.data(for: fetch)
        try check(packResponse)
        let reply = PktLine.read(packReply) { $0.hasPrefix("NAK") || $0.hasPrefix("ACK") }
        let objects = try GitPack.read(packReply.subdata(in: (packReply.startIndex + reply.end)..<packReply.endIndex))

        // 3. Every page in the commit's tree, folders included.
        guard let commit = objects[head] else { throw GitWireError.badResponse("commit missing") }
        var pages: [WikiPage] = []
        func walk(_ treeSHA: String, _ prefix: String) throws {
            guard let tree = objects[treeSHA] else { throw GitWireError.badResponse("tree missing") }
            for entry in try GitTree.parse(tree.data) {
                let path = prefix + entry.name
                if entry.isTree {
                    try walk(entry.sha, path + "/")
                } else if WikiPage.pageExtensions.contains((entry.name as NSString).pathExtension.lowercased()) {
                    pages.append(WikiPage(path: path, sha: entry.sha))
                }
            }
        }
        try walk(try GitCommit.treeSHA(of: commit.data), "")
        pages.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return WikiSnapshot(repo: repo, ref: ref, head: head, objects: objects, pages: pages)
    }

    /// Saves one page as one commit.
    func saveWikiPage(_ page: WikiPage, text: String, message: String, in wiki: WikiSnapshot,
                      author: String, email: String) async throws {
        guard let commit = wiki.objects[wiki.head] else { throw GitWireError.badResponse("commit missing") }
        let blob = GitObject(type: .blob, data: Data(text.utf8))
        var newObjects = [blob]

        // Rebuild each folder on the page's path, deepest first, pointing at the new blob.
        func rewrite(_ treeSHA: String, _ components: ArraySlice<String>) throws -> String {
            guard let tree = wiki.objects[treeSHA], let name = components.first else {
                throw GitWireError.badResponse("tree missing")
            }
            var entries = try GitTree.parse(tree.data)
            guard let index = entries.firstIndex(where: { $0.name == name }) else {
                throw GitWireError.badResponse("page missing")
            }
            if components.count == 1 {
                entries[index].sha = blob.sha
            } else {
                entries[index].sha = try rewrite(entries[index].sha, components.dropFirst())
            }
            let newTree = GitObject(type: .tree, data: GitTree.serialize(entries))
            newObjects.append(newTree)
            return newTree.sha
        }
        let rootTree = try rewrite(try GitCommit.treeSHA(of: commit.data),
                                   ArraySlice(page.path.split(separator: "/").map(String.init)))
        let newCommit = GitCommit.make(tree: rootTree, parent: wiki.head, author: author, email: email, message: message)
        newObjects.append(newCommit)

        var push = gitRequest(Self.gitHost.appendingPathComponent("\(wiki.repo).wiki.git/git-receive-pack"))
        push.httpMethod = "POST"
        push.setValue("application/x-git-receive-pack-request", forHTTPHeaderField: "Content-Type")
        push.httpBody = PktLine.line("\(wiki.head) \(newCommit.sha) \(wiki.ref)\0report-status agent=page-workshop\n")
            + PktLine.flush + (try GitPack.write(newObjects))
        let (reply, response) = try await session.data(for: push)
        try check(response)
        let status = PktLine.read(reply).lines.compactMap { $0?.trimmingCharacters(in: .newlines) }
        guard status.contains("unpack ok") else {
            throw WikiSaveError.refused(status.first ?? "no answer")
        }
        guard status.contains("ok \(wiki.ref)") else {
            let reason = status.first { $0.hasPrefix("ng ") } ?? "no answer"
            if reason.contains("fetch first") || reason.contains("non-fast-forward") || reason.contains("stale")
                || reason.contains("cannot lock ref") {  // REM: what GitHub actually said in the 2026-12-01 test
                throw WikiSaveError.changedOnGitHub
            }
            throw WikiSaveError.refused(reason)
        }
    }

    /// GitHub's own Markdown rendering, the same HTML the wiki shows.
    func renderMarkdown(_ text: String, context repo: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.github.com/markdown")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.httpBody = try JSONEncoder().encode(["text": text, "mode": "gfm", "context": repo])
        let (data, response) = try await session.data(for: request)
        try check(response)
        return String(decoding: data, as: UTF8.self)
    }

    private func gitRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        let credential = Data("x-access-token:\(token)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        request.setValue("git/2.0 (Page Workshop)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw GitHubError.noResponse }
        guard (200..<300).contains(http.statusCode) else { throw GitHubError.http(http.statusCode, nil) }
    }
}
