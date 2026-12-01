//
//  GitHubClient+Files.swift
//  Page Workshop
//
//  // REM: Reading the site's files and publishing changes.
//  // REM: Publish uses the Git Data API (blob → tree → commit → move the branch) so several files
//  // REM: land as ONE commit — a new post and its section index together, never half of it
//  // REM: (Claude + Grok design notes, 2026-11-29). The branch is only ever fast-forwarded: never forced.
//

import Foundation

extension GitHubClient {

    // MARK: Reading

    /// Every file on the branch, with the blob SHA of each.
    func files(of repo: String, branch: String) async throws -> [GitHubTreeEntry] {
        let tree: GitHubTree = try await get(
            "repos/\(repo)/git/trees/\(branch)", query: ["recursive": "1"]
        )
        return tree.tree.filter { $0.type == "blob" }
    }

    /// The text of one file, by blob SHA.
    func text(of repo: String, blobSHA: String) async throws -> String {
        let blob: GitHubBlob = try await get("repos/\(repo)/git/blobs/\(blobSHA)")
        let cleaned = blob.content.replacingOccurrences(of: "\n", with: "")
        guard let data = Data(base64Encoded: cleaned),
              let text = String(data: data, encoding: .utf8) else {
            throw PublishError.notText
        }
        return text
    }

    /// The blob SHA of `path` at the tip of `branch` right now, or nil if the file is gone.
    func currentBlobSHA(of repo: String, path: String, branch: String) async throws -> String? {
        do {
            let item: GitHubContentItem = try await get(
                "repos/\(repo)/contents/\(Self.escaped(path))", query: ["ref": branch]
            )
            return item.sha
        } catch GitHubError.http(404, _) {
            return nil
        }
    }

    // MARK: Publishing

    /// Writes every change as ONE commit on `branch`.
    ///
    /// - Parameter expected: for each path, the blob SHA the user started editing from (nil for a
    ///   new file). If someone else changed that file since, nothing is written.
    @discardableResult
    func publish(
        _ changes: [String: String],
        expected: [String: String?],
        binary: [String: Data] = [:],
        deletions: [String] = [],
        message: String,
        to repo: String,
        branch: String
    ) async throws -> GitHubRef {
        // 1. Refuse to overwrite a change made elsewhere since the file was opened.
        for (path, original) in expected {
            let now = try await currentBlobSHA(of: repo, path: path, branch: branch)
            if now != original { throw PublishError.changedElsewhere(path) }
        }

        // 2. Where the branch is now.
        let head: GitHubRef = try await get("repos/\(repo)/git/ref/heads/\(branch)")
        let headCommit: GitHubCommitObject = try await get("repos/\(repo)/git/commits/\(head.object.sha)")

        // 3. One blob per changed file.
        var entries: [TreeEntryBody] = []
        for (path, text) in changes.sorted(by: { $0.key < $1.key }) {
            let blob: GitHubSHA = try await post(
                "repos/\(repo)/git/blobs",
                BlobBody(content: Data(text.utf8).base64EncodedString())
            )
            entries.append(TreeEntryBody(path: path, sha: blob.sha))
        }
        // REM: Images (a blog entry's photo) ride in the same commit as the page that shows them.
        for (path, data) in binary.sorted(by: { $0.key < $1.key }) {
            let blob: GitHubSHA = try await post(
                "repos/\(repo)/git/blobs",
                BlobBody(content: data.base64EncodedString())
            )
            entries.append(TreeEntryBody(path: path, sha: blob.sha))
        }
        // REM: A null SHA removes the file in this commit (Delete Entry). It stays in git history,
        // REM: so nothing is ever lost: History can bring it back.
        for path in deletions.sorted() {
            entries.append(TreeEntryBody(path: path, sha: nil))
        }

        // 4. A tree on top of the current one, then the commit.
        let tree: GitHubSHA = try await post(
            "repos/\(repo)/git/trees",
            TreeBody(baseTree: headCommit.tree.sha, tree: entries)
        )
        let commit: GitHubSHA = try await post(
            "repos/\(repo)/git/commits",
            CommitBody(message: message, tree: tree.sha, parents: [head.object.sha])
        )

        // 5. Move the branch forward. force=false: if it moved meanwhile, GitHub refuses.
        do {
            return try await send(
                "PATCH", "repos/\(repo)/git/refs/heads/\(branch)",
                body: try Self.bodyEncoder.encode(RefBody(sha: commit.sha, force: false))
            )
        } catch GitHubError.http(422, _) {
            throw PublishError.branchMoved
        }
    }

    // MARK: Helpers

    private func post<T: Decodable, B: Encodable>(_ path: String, _ body: B) async throws -> T {
        try await send("POST", path, body: try Self.bodyEncoder.encode(body))
    }

    /// REM: Grok's audit: typed Codable request bodies, not [String: Any] and JSONSerialization.
    /// REM: Keys go out snake_case (base_tree), as GitHub expects.
    private static var bodyEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await send("GET", path, query: query)
    }

    static func escaped(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }
}

// MARK: - Request bodies (Git Data API)

private struct BlobBody: Encodable {
    let content: String
    var encoding = "base64"
}

private struct TreeEntryBody: Encodable {
    let path: String
    var mode = "100644"
    var type = "blob"
    /// nil removes the file in this commit; it must go out as JSON null, not be left out.
    let sha: String?

    enum CodingKeys: String, CodingKey { case path, mode, type, sha }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(mode, forKey: .mode)
        try container.encode(type, forKey: .type)
        if let sha { try container.encode(sha, forKey: .sha) } else { try container.encodeNil(forKey: .sha) }
    }
}

private struct TreeBody: Encodable {
    let baseTree: String
    let tree: [TreeEntryBody]
}

private struct CommitBody: Encodable {
    let message: String
    let tree: String
    let parents: [String]
}

private struct RefBody: Encodable {
    let sha: String
    let force: Bool
}

enum PublishError: LocalizedError {
    case notText
    case changedElsewhere(String)
    case branchMoved

    var errorDescription: String? {
        switch self {
        case .notText:
            return "This file isn't text, so it can't be edited here."
        case .changedElsewhere(let path):
            return "\(path) was changed on GitHub after you opened it. Nothing was published. Reload the page to get the newest version, then make your edit again."
        case .branchMoved:
            return "Someone published to this website while you were publishing. Nothing was changed. Try again."
        }
    }
}

// MARK: Models

struct GitHubTree: Decodable {
    let tree: [GitHubTreeEntry]
}

struct GitHubTreeEntry: Decodable, Identifiable, Hashable {
    let path: String
    let type: String
    let sha: String
    let size: Int?
    var id: String { path }

    var name: String { (path as NSString).lastPathComponent }
    var folder: String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "Top Level" : parent
    }
}

struct GitHubBlob: Decodable {
    let content: String
}

struct GitHubContentItem: Decodable {
    let sha: String
}

struct GitHubSHA: Decodable {
    let sha: String
}

struct GitHubRef: Decodable {
    let object: GitHubSHA
}

struct GitHubCommitObject: Decodable {
    let tree: GitHubSHA
}
