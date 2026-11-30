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
            Section {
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

            Section {
                Text("Your token is stored only in this device's Keychain.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Sign In to GitHub")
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
