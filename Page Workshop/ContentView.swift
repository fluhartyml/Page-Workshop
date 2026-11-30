//
//  ContentView.swift
//  Page Workshop
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "doc.richtext")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Page Workshop")
                    .font(.title)
                // REM: Build-number standard — version · build · SHA, readable off the device.
                Text(versionLine)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Version")
            }
            .padding()
            .navigationTitle("Page Workshop")
        }
    }

    private var versionLine: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Version \(version) · Build \(BuildStamp.number) · \(BuildStamp.commit)"
    }
}

#Preview {
    ContentView()
}
