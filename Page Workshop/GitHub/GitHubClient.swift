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

    /// Every repository the account can see, newest activity first.
    /// ⚠️ A fine-grained token also gets READ access to every public repo, and `permissions`
    /// describes the account, not the token — so this list alone can't say what the token may change.
    func repositories() async throws -> [GitHubRepository] {
        var all: [GitHubRepository] = []
        var page = 1
        while true {
            let batch: [GitHubRepository] = try await get(
                "user/repos",
                query: ["per_page": "100", "page": String(page), "sort": "pushed"]
            )
            all.append(contentsOf: batch)
            if batch.count < 100 { break }
            page += 1
        }
        return all
    }

    /// Websites (GitHub Pages on) that this token can write to.
    // REM: His word 2026-11-30: "only show websites it has write permission on".
    func writableWebsites() async throws -> [GitHubRepository] {
        let sites = try await repositories().filter { $0.hasPages && ($0.permissions?.push ?? true) }
        return try await withThrowingTaskGroup(of: (GitHubRepository, Bool).self) { group in
            for site in sites {
                group.addTask { (site, try await canWrite(to: site.fullName)) }
            }
            var writable: Set<Int> = []
            for try await (site, ok) in group where ok { writable.insert(site.id) }
            return sites.filter { writable.contains($0.id) }
        }
    }

    /// Asks GitHub whether this token may write to `repo`, WITHOUT writing anything.
    // REM: GitHub has no endpoint that lists a fine-grained token's repositories. So send a save
    // REM: request with an empty body: a token with write access gets 422 (invalid request — nothing
    // REM: is created; checked 2026-11-30), a token without it gets 403 or 404.
    func canWrite(to repo: String) async throws -> Bool {
        do {
            let _: IgnoredBody = try await send(
                "PUT", "repos/\(repo)/contents/.page-workshop-access-check", body: Data("{}".utf8)
            )
            return true
        } catch GitHubError.http(422, _) {
            return true
        } catch GitHubError.http(403, _), GitHubError.http(404, _) {
            return false
        }
    }

    /// One repository, fresh from GitHub (its description included).
    func repository(_ repo: String) async throws -> GitHubRepository {
        try await get("repos/\(repo)")
    }

    /// Changes a repository's description (the "About" text on GitHub).
    // REM: His word 2026-12-01: "yes add description editing". GitHub allows this only when the
    // REM: token has Administration: Read and write; without it the answer is 403.
    func setDescription(_ description: String, of repo: String) async throws -> GitHubRepository {
        struct Body: Encodable { let description: String }
        return try await send("PATCH", "repos/\(repo)", body: try JSONEncoder().encode(Body(description: description)))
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
        try await send("GET", path, query: query)
    }

    func send<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil
    ) async throws -> T {
        var components = URLComponents(
            url: Self.api.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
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

/// Any JSON object; used where only the status code matters.
private struct IgnoredBody: Decodable {}
