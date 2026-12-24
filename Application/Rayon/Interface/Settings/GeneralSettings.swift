//
//  GeneralSettings.swift
//  Rayon
//
//  Settings › General: sessions, recent servers, and the appearance, which
//  the Mac shows under Interface.
//

import RayonModule
import SwiftUI

struct AppearanceSettings: View {
    @AppSetting(AppSettings.appearance, title: "Light or dark") private var appearance
    @AppSetting(AppSettings.animatesHome, title: "Animate Home") private var animatesHome

    var body: some View {
        #if os(macOS)
            LabeledContent {
                AppearancePicker(selection: $appearance)
            } label: {
                Text("Light or dark")
                Text("Terminal colors are set under Colors.")
            }
        #else
            Picker(selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Light or dark")
                Text("Terminal colors are set under Colors.")
            }
        #endif
        Toggle(isOn: $animatesHome) {
            Text("Animate Home")
            Text("The moving background behind Quick Connect.")
        }
    }
}

struct SessionSettings: View {
    @AppSetting(AppSettings.showsSessionOnConnect, title: "Show a session when it connects") private var showsOnConnect
    @AppSetting(AppSettings.confirmsClosingSession, title: "Ask before closing a session") private var confirmsClose

    var body: some View {
        Toggle(isOn: $showsOnConnect) {
            Text("Show a session when it connects")
            #if os(macOS)
                Text("Switch to a terminal as soon as it opens.")
            #else
                Text("Open the terminal as soon as it connects.")
            #endif
        }
        Toggle(isOn: $confirmsClose) {
            Text("Ask before closing a session")
            #if os(macOS)
                Text("Confirm before closing everything on a server, or quitting. A terminal closed on its own can be brought back.")
            #else
                Text("Confirm before closing a connected terminal.")
            #endif
        }
    }
}

struct RecentSettings: View {
    @AppSetting(AppSettings.remembersRecent, title: "Remember recent servers") private var remembersRecent
    @AppSetting(AppSettings.recentLimit, title: "Number to keep") private var recentLimit
    @AppSetting(AppSettings.remembersRecentCommands, title: "Include Quick Connect commands") private var remembersCommands

    var body: some View {
        Toggle(isOn: $remembersRecent) {
            Text("Remember recent servers")
            #if os(macOS)
                Text("Listed on Home and in New Session.")
            #else
                Text("Listed under Quick Connect on Home.")
            #endif
        }
        LabeledContent("Number to keep") {
            // The value before the arrows, as the system's own steppers have it.
            HStack {
                Text(recentLimit, format: .number).monospacedDigit()
                Stepper("Number to keep", value: $recentLimit, in: 1 ... 50)
                    .labelsHidden()
            }
        }
        .disabled(!remembersRecent)
        Toggle(isOn: $remembersCommands) {
            Text("Include Quick Connect commands")
            #if os(macOS)
                Text("Also remember user@host commands.")
            #else
                Text("Also remember user@host commands typed on Home.")
            #endif
        }
        .disabled(!remembersRecent)
    }
}
