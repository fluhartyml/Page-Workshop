//
//  PageWorkshopApp.swift
//  Page Workshop
//
//  // REM: Clean-room multiplatform SwiftUI app — iPhone, iPad and Mac only.
//  // REM: His word 2026-11-29: no Apple TV, no Watch. Name locked 2026-11-30 ("you guys name it").
//

import SwiftUI

@main
struct PageWorkshopApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            EditorCommands()
            GitHubCommands()
        }
    }
}
