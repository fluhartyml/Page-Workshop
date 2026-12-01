//
//  ContentView.swift
//  Page Workshop
//
//  // REM: Routes by account phase: sign in → choose the website → the workspace (sidebar of pages + editor).
//

import SwiftUI

struct ContentView: View {
    @State private var account = AccountModel()
    @State private var gitHubLink = GitHubLinkModel()

    var body: some View {
        Group {
            switch account.phase {
            case .checking:
                ProgressView("Signing in…")
            case .signedOut:
                NavigationStack { SignInView() }
                    .onAppear { gitHubLink.current = nil }
            case .choosingSite:
                NavigationStack { SitePickerView() }
            case .ready:
                WorkspaceView()
            }
        }
        .environment(account)
        .environment(gitHubLink)
        // REM: The GitHub menu command goes where the open screen's GitHub button goes.
        .focusedSceneValue(\.gitHubLink, gitHubLink.current)
        .task { await account.restore() }
    }
}

#Preview {
    ContentView()
}
