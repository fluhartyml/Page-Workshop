//
//  ContentView.swift
//  Page Workshop
//
//  // REM: Routes by account phase: sign in → choose the website → the site's home screen.
//

import SwiftUI

struct ContentView: View {
    @State private var account = AccountModel()

    var body: some View {
        NavigationStack {
            Group {
                switch account.phase {
                case .checking:
                    ProgressView("Signing in…")
                case .signedOut:
                    SignInView()
                case .choosingSite:
                    SitePickerView()
                case .ready:
                    SiteHomeView()
                }
            }
        }
        .environment(account)
        .task { await account.restore() }
    }
}

#Preview {
    ContentView()
}
