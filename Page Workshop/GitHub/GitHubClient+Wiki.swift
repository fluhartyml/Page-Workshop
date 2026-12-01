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
        switch try await wikiAdvertisement(of: repo, service: "git-receive-pack") {
        case 200:
            return .editable
        case 401, 403:
            return .readOnly
        default:
            // REM: 404 means either "no wiki repo yet" or "no access at all". Reading tells them
            // REM: apart: a wiki that can be read exists, so a refused push means read-only.
            return try await wikiAdvertisement(of: repo, service: "git-upload-pack") == 200
                ? .readOnly : .noPagesYet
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
