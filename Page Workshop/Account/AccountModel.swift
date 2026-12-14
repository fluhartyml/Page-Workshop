//
//  AccountModel.swift
//  Page Workshop
//
//  // REM: Ship agnostic — the user signs in and picks the repo and branch. Nothing about any one
//  // REM: person's account or site is built in (his rule: shipped apps never use his setup).
//  // REM: Repo and branch persist across launches (his rule: every setting and state persists).
//

import Foundation
import Observation

@Observable
final class AccountModel {
    enum Phase: Equatable {
        case checking
        case signedOut
        case choosingSite
        case ready
    }

    private(set) var phase: Phase = .checking
    private(set) var user: GitHubUser?
    var errorMessage: String?

    private(set) var repositoryName: String? {
        didSet { UserDefaults.standard.set(repositoryName, forKey: Keys.repository) }
    }
    private(set) var branchName: String? {
        didSet { UserDefaults.standard.set(branchName, forKey: Keys.branch) }
    }

    private(set) var client: GitHubClient?

    private enum Keys {
        static let repository = "siteRepository"
        static let branch = "siteBranch"
    }

    init() {
        repositoryName = UserDefaults.standard.string(forKey: Keys.repository)
        branchName = UserDefaults.standard.string(forKey: Keys.branch)
    }

    /// Restores the saved token, if any, and checks it with GitHub.
    func restore() async {
        #if DEBUG
        // REM: Robot tests (02.001, 2026-12-13): -resetSignIn clears the stored token so the Sign In screen shows on
        // REM: every test run. Debug builds only; shipped builds never read this argument.
        if ProcessInfo.processInfo.arguments.contains("-resetSignIn") {
            KeychainStore.delete()
            phase = .signedOut
            return
        }
        #endif
        guard let token = KeychainStore.read() else {
            phase = .signedOut
            return
        }
        await signIn(with: token, saving: false)
    }

    func signIn(with rawToken: String, saving: Bool = true) async {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        errorMessage = nil
        let candidate = GitHubClient(token: token)
        do {
            let user = try await candidate.currentUser()
            if saving { try KeychainStore.save(token) }
            self.user = user
            self.client = candidate
            phase = (repositoryName != nil && branchName != nil) ? .ready : .choosingSite
        } catch GitHubError.noResponse where !saving {
            // Offline at launch with a saved token: keep the user signed in.
            client = candidate
            phase = (repositoryName != nil && branchName != nil) ? .ready : .choosingSite
        } catch {
            errorMessage = error.localizedDescription
            phase = .signedOut
        }
    }

    func choose(repository: String, branch: String) {
        repositoryName = repository
        branchName = branch
        phase = .ready
    }

    func changeSite() {
        phase = .choosingSite
    }

    /// True when a website is already chosen, so the picker can offer Cancel.
    var hasSite: Bool { repositoryName != nil && branchName != nil }

    /// Leaves the website picker without changing anything.
    func cancelSiteChange() {
        guard hasSite else { return }
        phase = .ready
    }

    func signOut() {
        KeychainStore.delete()
        client = nil
        user = nil
        repositoryName = nil
        branchName = nil
        phase = .signedOut
    }
}
