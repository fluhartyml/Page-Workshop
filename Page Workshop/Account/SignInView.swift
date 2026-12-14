//
//  SignInView.swift
//  Page Workshop
//
//  // REM: v1 signs in with a fine-grained personal access token. GitHub's device-flow sign-in needs
//  // REM: a registered OAuth app client ID; it can replace this screen once one exists.
//  // REM: Shipped text is second person and names nobody.
//

import SwiftUI

struct SignInView: View {
    @Environment(AccountModel.self) private var account
    @State private var token = ""
    @State private var isWorking = false

    private let newTokenURL = URL(string: "https://github.com/settings/personal-access-tokens/new")!

    var body: some View {
        Form {
            // REM  Amber 02.001 (a), LOCKED. His words: "Truncating and do i have to get a new token per device or does it
            // REM  use a container cell?" and "lock it in please". The title was cut off as "Sign In to Git…". An iPhone
            // REM  large title truncates instead of wrapping and the HIG wants short titles, so the title is just
            // REM  "Sign In" with "Connect your GitHub account" as plain text under it. Text is not shrunk.
            Section {
                Text("Connect your GitHub account")
                    .font(.headline)
                    .accessibilityIdentifier("signIn.subtitle")
                Text("Page Workshop edits your website's files on GitHub and publishes your changes.")
                Text("To sign in, create a fine-grained token on GitHub. Give it access to your website's repository, with Contents set to Read and write and Pages set to Read-only.")
                    .foregroundStyle(.secondary)
                Link("Create a Token on GitHub", destination: newTokenURL)
                    .accessibilityLabel("Create token")
            }

            Section("Token") {
                SecureField("Paste your token", text: $token)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(signIn)
                    .accessibilityLabel("Token")
            }

            if let message = account.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button(action: signIn) {
                    HStack {
                        Text("Sign In")
                        if isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Sign in")
            }

            #if DEBUG
            // REM: Robot test hook (02.001): -keychainSelfTest runs a save, read-back, delete check on a separate
            // REM: Keychain entry and shows only PASS or FAIL, never a value.
            if ProcessInfo.processInfo.arguments.contains("-keychainSelfTest") {
                Section {
                    Text(KeychainStore.selfTest())
                        .accessibilityIdentifier("keychainSelfTest.result")
                }
            }
            #endif

            Section {
                // REM  Amber 02.001 (b): his words "in other words is it persistant across devices". The token syncs
                // REM  through iCloud Keychain, so this note must say so (it used to say this device only).
                Text("Your token is stored in your Keychain. With iCloud Keychain on, it works on every device you are signed in to, so you only need one token.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Sign In")
    }

    private func signIn() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            await account.signIn(with: token)
            isWorking = false
            if account.errorMessage == nil { token = "" }
        }
    }
}
