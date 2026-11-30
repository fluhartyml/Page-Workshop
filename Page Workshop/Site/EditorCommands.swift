//
//  EditorCommands.swift
//  Page Workshop
//
//  // REM: Grok's audit afdd4ec: Command-1, 2 and 3 switch Code · Visual · Preview, the usual pattern.
//  // REM: They live in the View menu (Mac) and the keyboard-shortcut list (iPad), so they are never
//  // REM: shortcut-only: the segmented control in the toolbar stays the visible way (Sticky Keys rule).
//

import SwiftUI

extension FocusedValues {
    @Entry var editorMode: Binding<PageEditorView.Mode>?
}

struct EditorCommands: Commands {
    @FocusedBinding(\.editorMode) private var mode

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Code") { mode = .code }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(mode == nil)
            Button("Visual") { mode = .visual }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(mode == nil)
            Button("Preview") { mode = .preview }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(mode == nil)
            Divider()
        }
    }
}
