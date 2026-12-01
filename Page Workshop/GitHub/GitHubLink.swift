//
//  GitHubLink.swift
//  Page Workshop
//
//  // REM: His ask 2026-12-01: "there should be a link almost accessable everyehere in the app to
//  // REM: click for quick access to my github page" — and where it goes follows where you are:
//  // REM: "if they are coming from settings related areas maybe the profile and if the user is in a
//  // REM: brnch sould the effected branch show? or wherever in the github the user is".
//  // REM: ONE button per screen (his "not two, one" rule), never a second one in the sidebar on
//  // REM: iPad or Mac. HIG is the tie breaker (his word 2026-12-01). HIG Toolbars: the trailing
//  // REM: edge holds "important items that need to remain available"; prefer a system symbol
//  // REM: without a border; "Make every toolbar item available as a command in the menu bar."
//  // REM: So the same link is the GitHub menu's one command on the Mac.
//  // REM: Ship agnostic: every address is built from the signed-in account and the open screen.
//

import SwiftUI
import Observation

/// Where the GitHub button goes from the screen that is open.
struct GitHubLink: Equatable {
    /// What it opens, in words: "Profile", "Repository", "File", "Wiki Page"…
    let noun: String
    let url: URL

    /// The button's and menu command's name, e.g. "Open Profile on GitHub".
    var title: String { "Open \(noun) on GitHub" }

    private static func make(_ noun: String, _ path: String, query: String? = nil) -> GitHubLink? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.percentEncodedPath = "/" + path
        components.percentEncodedQuery = query
        return components.url.map { GitHubLink(noun: noun, url: $0) }
    }

    private static func encoded(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    /// The account's own page: account and website-choosing screens.
    static func profile(_ login: String?) -> GitHubLink? {
        login.flatMap { make("Profile", encoded($0)) }
    }

    /// Every repository on the account: the Wikis list, which spans them all.
    static func repositories(_ login: String?) -> GitHubLink? {
        login.flatMap { make("Repositories", encoded($0), query: "tab=repositories") }
    }

    /// The website's repository, showing the branch being edited.
    static func branch(_ repo: String?, _ branch: String?) -> GitHubLink? {
        guard let repo, let branch else { return nil }
        return make("Repository", "\(encoded(repo))/tree/\(encoded(branch))")
    }

    /// One file on the branch being edited.
    static func file(_ path: String, repo: String?, branch: String?, noun: String = "File") -> GitHubLink? {
        guard let repo, let branch else { return nil }
        return make(noun, "\(encoded(repo))/blob/\(encoded(branch))/\(encoded(path))")
    }

    /// A folder on the branch being edited.
    static func folder(_ path: String, repo: String?, branch: String?, noun: String) -> GitHubLink? {
        guard let repo, let branch else { return nil }
        return make(noun, "\(encoded(repo))/tree/\(encoded(branch))/\(encoded(path))")
    }

    /// One commit.
    static func commit(_ sha: String, repo: String?) -> GitHubLink? {
        repo.flatMap { make("Change", "\(encoded($0))/commit/\(encoded(sha))") }
    }

    /// A repository's wiki.
    static func wiki(_ repo: String) -> GitHubLink? {
        make("Wiki", "\(encoded(repo))/wiki")
    }

    /// One wiki page. GitHub names a wiki page by its file name without the extension.
    static func wikiPage(_ path: String, repo: String) -> GitHubLink? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return make("Wiki Page", "\(encoded(repo))/wiki/\(encoded(name))")
    }
}

/// The link for the screen in front, shared by the toolbar button and the menu command.
@Observable
final class GitHubLinkModel {
    var current: GitHubLink?
}

extension FocusedValues {
    @Entry var gitHubLink: GitHubLink?
}

/// The window's one Refresh, handed to every screen so it rides in that screen's own toolbar.
/// REM: Build 29 on his screen: a toolbar on the detail NavigationStack vanished whenever a screen
/// REM: was pushed on top (a wiki page had no Refresh). Each screen now carries it, next to GitHub.
struct WindowRefresh {
    let isBusy: Bool
    /// Goes up by one on every press. Open editors watch it through the environment, which
    /// reaches pushed screens reliably (a value passed through NavigationLink may not).
    var count = 0
    let action: () -> Void
}

extension EnvironmentValues {
    @Entry var windowRefresh: WindowRefresh?
}

/// The GitHub menu: one command, the same place the toolbar button goes.
struct GitHubCommands: Commands {
    @FocusedValue(\.gitHubLink) private var link
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandMenu("GitHub") {
            Button(link?.title ?? "Open on GitHub") {
                if let url = link?.url { openURL(url) }
            }
            .disabled(link == nil)
        }
    }
}

private struct GitHubLinkModifier: ViewModifier {
    @Environment(GitHubLinkModel.self) private var model: GitHubLinkModel?
    @Environment(\.openURL) private var openURL
    @Environment(\.windowRefresh) private var refresh
    let link: GitHubLink?
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .toolbar {
                if isShown, let refresh {
                    ToolbarItem {
                        Button(action: refresh.action) {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .keyboardShortcut("r", modifiers: .command)
                        .disabled(refresh.isBusy)
                        .accessibilityLabel("Refresh")
                    }
                }
                if isShown, let link {
                    ToolbarItem {
                        Button {
                            openURL(link.url)
                        } label: {
                            Label(link.title, systemImage: "arrow.up.forward.app")
                        }
                        .help(link.title)
                        .accessibilityLabel("GitHub \(link.noun.lowercased())")
                    }
                }
                if isShown, refresh != nil || link != nil {
                    // REM: HIG Toolbars: "Group toolbar items logically by function." Refresh and
                    // REM: GitHub act on the window, not the page, so a fixed space keeps them out of
                    // REM: Undo · Publish's group (his build 28 screen showed all four in one group).
                    ToolbarSpacer(.fixed)
                }
            }
            // REM: The screen in front names the menu command's destination too. onAppear fires
            // REM: again when a pushed screen is closed, so going back hands the link back.
            .onAppear { if isShown { model?.current = link } }
            .onChange(of: link) { _, new in if isShown { model?.current = new } }
    }
}

extension View {
    /// Adds this screen's Refresh (when the window has one) and its one GitHub button. `isShown` false leaves it off (the sidebar on iPad
    /// and Mac, where the open screen beside it already has one).
    func gitHubLink(_ link: GitHubLink?, isShown: Bool = true) -> some View {
        modifier(GitHubLinkModifier(link: link, isShown: isShown))
    }
}
