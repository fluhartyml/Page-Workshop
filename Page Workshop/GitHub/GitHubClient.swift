//
//  GitHubClient.swift
//  Page Workshop
//
//  // REM: GitHub REST API, not local git — iOS has no git CLI and libgit2 is a heavy dependency
//  // REM: (Claude + Grok design notes, 2026-11-29). Publishing will use the Git Data API so a post
//  // REM: and its section index land in ONE commit, never half of it.
//

import Foundation

struct GitHubClient {
    let token: String
    var session: URLSession = .shared

    private static let api = URL(string: "https://api.github.com")!

    // MARK: Account

    func currentUser() async throws -> GitHubUser {
        try await get("user")
    }

    // MARK: Repositories

    /// Every repository the token can push to, newest activity first.
    func repositories() async throws -> [GitHubRepository] {
        var all: [GitHubRepository] = []
        var page = 1
        while true {
            let batch: [GitHubRepository] = try await get(
                "user/repos",
                query: ["per_page": "100", "page": String(page), "sort": "pushed"]
            )
            all.append(contentsOf: batch.filter { $0.permissions?.push ?? true })
            if batch.count < 100 { break }
            page += 1
        }
        return all
    }

    func branches(of repo: String) async throws -> [GitHubBranch] {
        try await get("repos/\(repo)/branches", query: ["per_page": "100"])
    }

    func latestCommit(of repo: String, branch: String) async throws -> GitHubCommit {
        try await get("repos/\(repo)/commits/\(branch)")
    }

    /// GitHub Pages settings for the repo, or nil when Pages isn't turned on.
    func pages(of repo: String) async throws -> GitHubPages? {
        do {
            return try await get("repos/\(repo)/pages")
        } catch GitHubError.http(404, _) {
            return nil
        }
    }

    func latestPagesBuild(of repo: String) async throws -> GitHubPagesBuild? {
        do {
            return try await get("repos/\(repo)/pages/builds/latest")
        } catch GitHubError.http(404, _) {
            return nil
        }
    }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var components = URLComponents(
            url: Self.api.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.noResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(GitHubMessage.self, from: data))?.message
            throw GitHubError.http(http.statusCode, message)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: data)
    }
}

enum GitHubError: LocalizedError {
    case noResponse
    case http(Int, String?)

    var errorDescription: String? {
        switch self {
        case .noResponse:
            return "GitHub didn't answer. Check your internet connection and try again."
        case .http(401, _):
            return "GitHub didn't accept this token. It may be mistyped, expired or revoked."
        case .http(403, let message):
            return "GitHub refused the request. \(message ?? "Your token may not have access to this repository.")"
        case .http(let code, let message):
            return "GitHub returned an error (\(code)). \(message ?? "")"
        }
    }
}

private struct GitHubMessage: Decodable {
    let message: String
}
