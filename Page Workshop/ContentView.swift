//
//  ContentView.swift
//  Page Workshop
//
//  // REM: Routes by account phase: sign in → choose the website → the workspace (sidebar of pages + editor).
//

import SwiftUI

struct ContentView: View {
    @State private var account = AccountModel()

    var body: some View {
        Group {
            switch account.phase {
            case .checking:
                ProgressView("Signing in…")
            case .signedOut:
                NavigationStack { SignInView() }
            case .choosingSite:
                NavigationStack { SitePickerView() }
            case .ready:
                WorkspaceView()
            }
        }
        .environment(account)
        .task { await account.restore() }
    }
}

#Preview {
    ContentView()
}
