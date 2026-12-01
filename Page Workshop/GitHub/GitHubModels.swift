//
//  GitHubModels.swift
//  Page Workshop
//
//  // REM: Only the fields the app shows or acts on. Keys arrive snake_case and are converted.
//

import Foundation

struct GitHubUser: Decodable, Equatable {
    let id: Int?
    let login: String
    let name: String?
}

struct GitHubRepository: Decodable, Identifiable, Hashable {
    let id: Int
    let fullName: String
    let name: String
    let description: String?
    let defaultBranch: String
    let hasPages: Bool
    let hasWiki: Bool
    let `private`: Bool
    let pushedAt: Date?
    let permissions: Permissions?

    struct Permissions: Decodable, Hashable {
        let push: Bool
    }
}

struct GitHubBranch: Decodable, Identifiable, Hashable {
    let name: String
    var id: String { name }
}

struct GitHubCommit: Decodable {
    let sha: String
    let commit: Detail
    // REM: GitHub's single-commit endpoint (commits/{ref}) already lists the files the commit
    // REM: touched, so the Newest Change screen needs no second request. Optional because the
    // REM: list endpoints leave it out.
    let files: [GitHubChangedFile]?

    struct Detail: Decodable {
        let message: String
        let author: Author

        struct Author: Decodable {
            let name: String
            let date: Date
        }
    }

    var shortSHA: String { String(sha.prefix(7)) }
    var title: String { commit.message.components(separatedBy: .newlines).first ?? "" }
}

struct GitHubChangedFile: Decodable, Identifiable, Hashable {
    let filename: String
    /// added, removed, modified, renamed, copied, changed or unchanged.
    let status: String
    let additions: Int
    let deletions: Int
    let previousFilename: String?
    var id: String { filename }
    var name: String { (filename as NSString).lastPathComponent }
}

struct GitHubPages: Decodable {
    let htmlUrl: URL?
    let cname: String?
    let status: String?
}

struct GitHubPagesBuild: Decodable {
    let status: String
    let updatedAt: Date?
    let commit: String?
}
