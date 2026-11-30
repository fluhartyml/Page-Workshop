//
//  DraftStore.swift
//  Page Workshop
//
//  // REM: Unpublished edits are kept on disk, so quitting the app or switching pages never loses
//  // REM: work (his rule: every setting and state persists across launches).
//  // REM: Each draft remembers which version of the file it started from, so publishing can refuse
//  // REM: to overwrite a change somebody made on GitHub in the meantime.
//

import Foundation

struct Draft: Codable, Equatable {
    var text: String
    /// Blob SHA the edit started from; nil for a brand-new file.
    var baseSHA: String?
    var saved: Date
}

enum DraftStore {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Drafts", isDirectory: true)
    }

    private static func url(repo: String, branch: String, path: String) -> URL {
        let key = "\(repo)@\(branch)/\(path)"
        let safe = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return folder.appendingPathComponent(safe).appendingPathExtension("json")
    }

    static func load(repo: String, branch: String, path: String) -> Draft? {
        guard let data = try? Data(contentsOf: url(repo: repo, branch: branch, path: path)) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    static func save(_ draft: Draft, repo: String, branch: String, path: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(draft)
            try data.write(to: url(repo: repo, branch: branch, path: path), options: .atomic)
        } catch {
            // A draft that can't be written is still in memory; the editor keeps showing it.
        }
    }

    static func discard(repo: String, branch: String, path: String) {
        try? FileManager.default.removeItem(at: url(repo: repo, branch: branch, path: path))
    }
}
