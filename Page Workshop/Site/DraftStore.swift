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

    /// REM: Grok's audit: a failed save used to be swallowed. It throws now, so the editor can say
    /// REM: the draft wasn't kept (the text is still in the editor until the page is left).
    static func save(_ draft: Draft, repo: String, branch: String, path: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(draft)
        try data.write(to: url(repo: repo, branch: branch, path: path), options: .atomic)
    }

    /// What the editor says when a draft can't be written.
    static func failureMessage(_ error: Error) -> String {
        "Your changes couldn't be saved as a draft on this device, so they'd be lost if you leave this page. Publish them, or copy them somewhere safe. (\(error.localizedDescription))"
    }

    static func discard(repo: String, branch: String, path: String) {
        try? FileManager.default.removeItem(at: url(repo: repo, branch: branch, path: path))
    }
}
