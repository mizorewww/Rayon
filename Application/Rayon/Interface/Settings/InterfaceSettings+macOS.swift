//
//  InterfaceSettings+macOS.swift
//  Rayon
//
//  Settings › Interface and Notifications on the Mac: how the window looks,
//  where terminals are listed, what a server shows in the menu bar, and what
//  a terminal in the background does to be noticed.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI
    import UserNotifications

    /// System, Light and Dark as small windows, as System Settings shows them.
    struct AppearancePicker: View {
        @Binding var selection: Appearance

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                ForEach(Appearance.allCases, id: \.self) { appearance in
                    let isSelected = appearance == selection
                    Button {
                        selection = appearance
                    } label: {
                        VStack(spacing: RX.Space.s1) {
                            thumbnail(appearance)
                                .frame(width: 66, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous))
                                .padding(2)
                                .overlay {
                                    RoundedRectangle(cornerRadius: RX.Radius.md + 2, style: .continuous)
                                        .strokeBorder(isSelected ? Color.rxAccent : Color.rxHairline, lineWidth: isSelected ? 2 : 1)
                                }
                            Text(appearance.title)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appearance.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }

        @ViewBuilder private func thumbnail(_ appearance: Appearance) -> some View {
            switch appearance {
            case .light: MiniatureWindow().environment(\.colorScheme, .light)
            case .dark: MiniatureWindow().environment(\.colorScheme, .dark)
            case .system:
                MiniatureWindow().environment(\.colorScheme, .light)
                    .overlay {
                        MiniatureWindow().environment(\.colorScheme, .dark)
                            .mask(alignment: .trailing) { Rectangle().frame(width: 35) }
                    }
            }
        }
    }

    /// The sidebar and a terminal, in the colors of its `colorScheme`.
    private struct MiniatureWindow: View {
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let ink: Color = colorScheme == .dark ? .white : .black
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach([14, 10, 12], id: \.self) { width in
                        Capsule().fill(ink.opacity(0.35)).frame(width: width, height: 3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 16, alignment: .leading)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ink.opacity(0.10))
                    .overlay(alignment: .topLeading) {
                        Capsule().fill(Color.rxAccent).frame(width: 16, height: 3).padding(4)
                    }
            }
            .padding(5)
            .background(colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
        }
    }

    struct SidebarSettings: View {
        @AppSetting(AppSettings.terminalTabPlacement, title: "Terminal tabs") private var placement
        @AppSetting(AppSettings.libraryShowsIcons, title: "Library") private var libraryShowsIcons

        var body: some View {
            Picker(selection: $placement) {
                ForEach(TerminalTabPlacement.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Terminal tabs")
                Text("With the sidebar hidden, they are always above the terminal.")
            }
            .rxSegmentedPicker()
            Picker(selection: $libraryShowsIcons) {
                Text("List").tag(false)
                Text("Icons").tag(true)
            } label: {
                Text("Library")
                Text("Servers, identities, snippets and port forwards.")
            }
            .rxSegmentedPicker()
        }
    }

    struct PaneSettings: View {
        @AppSetting(AppSettings.inactivePaneOpacity, title: "Dim inactive panes") private var opacity

        var body: some View {
            let dimming = Binding(get: { ((1 - opacity) * 100).rounded() }, set: { opacity = (100 - $0.rounded()) / 100 })
            LabeledContent {
                HStack {
                    Slider(value: dimming, in: 0 ... 60) { Text("Dim inactive panes") }
                        .labelsHidden()
                        .frame(width: 180)
                    Text(dimming.wrappedValue / 100, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            } label: {
                Text("Dim inactive panes")
                Text("In a split, the panes you are not typing in.")
            }
        }
    }

    struct MenuBarSettings: View {
        @AppSetting(AppSettings.menuBarIcon, title: "Icon") private var icon
        @AppSetting(AppSettings.menuBarShowsTraffic, title: "Show network traffic") private var showsTraffic

        var body: some View {
            Picker(selection: $icon) {
                ForEach(MenuBarIcon.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Icon")
                Text("The busier the server's CPU, the faster the cat runs and the fuller the bar.")
            }
            .rxSegmentedPicker()
            Toggle(isOn: $showsTraffic) {
                Text("Show network traffic")
                Text("The server's upload and download rates, beside the icon.")
            }
        }
    }

    /// A row for each event, a column for each way to tell of it.
    struct TerminalAlertSettings: View {
        private static let columns: [(title: LocalizedStringResource, alert: TerminalAlerts)] = [
            ("Notification", .notification), ("Dock badge", .dockBadge), ("Sound", .sound),
        ]

        var body: some View {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                ForEach(Self.columns, id: \.alert) { column in
                    Text(column.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: TerminalEventRow.columnWidth)
                }
            }
            .accessibilityHidden(true)
            ForEach(TerminalEvent.allCases, id: \.self) { event in
                TerminalEventRow(event: event, columns: Self.columns)
            }
        }
    }

    private struct TerminalEventRow: View {
        static let columnWidth: CGFloat = 84

        let event: TerminalEvent
        let columns: [(title: LocalizedStringResource, alert: TerminalAlerts)]
        @AppSetting private var alerts: TerminalAlerts

        init(event: TerminalEvent, columns: [(title: LocalizedStringResource, alert: TerminalAlerts)]) {
            self.event = event
            self.columns = columns
            _alerts = AppSetting(AppSettings.alerts(for: event), title: Self.title(of: event))
        }

        var body: some View {
            // Not a LabeledContent, which puts the boxes under a long label.
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(of: event))
                    Text(Self.explanation(of: event))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: RX.Space.s2)
                ForEach(columns, id: \.alert) { column in
                    Toggle(isOn: isOn(column.alert)) { Text(column.title) }
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .frame(width: Self.columnWidth)
                        .accessibilityLabel(Text("\(Text(Self.title(of: event))): \(Text(column.title))"))
                }
            }
        }

        private func isOn(_ alert: TerminalAlerts) -> Binding<Bool> {
            Binding(get: { alerts.contains(alert) }, set: { isOn in
                if isOn { alerts.insert(alert) } else { alerts.remove(alert) }
            })
        }

        private static func title(of event: TerminalEvent) -> LocalizedStringResource {
            switch event {
            case .bell: "Bell"
            case .commandFinished: "Command finished"
            case .commandFailed: "Command failed"
            case .message: "Message from a program"
            case .connectionLost: "Connection lost"
            }
        }

        private static func explanation(of event: TerminalEvent) -> LocalizedStringResource {
            switch event {
            case .bell: "A program rang the terminal's bell."
            case .commandFinished: "One that ran for 10 seconds or longer."
            case .commandFailed: "One that ran as long and ended with an error."
            case .message: "Sent with OSC 9 or OSC 777."
            case .connectionLost: "Rayon gave up reconnecting."
            }
        }
    }

    /// The sound alerts play, and whether macOS lets Rayon notify.
    struct AlertDeliverySettings: View {
        @AppSetting(AppSettings.alertSound, title: "Sound") private var sound
        @State private var permission: UNAuthorizationStatus?
        @Environment(\.controlActiveState) private var controlActiveState

        var body: some View {
            Picker("Sound", selection: $sound) {
                Text("System Alert").tag("")
                Divider()
                ForEach(TerminalAlertCenter.sounds, id: \.self) { Text($0).tag($0) }
            }
            .onChange(of: sound) { TerminalAlertCenter.playSound() }
            LabeledContent {
                if permission == .notDetermined {
                    Button("Allow…") { askForPermission() }
                } else {
                    Button("Open System Settings…") { openSystemSettings() }
                }
            } label: {
                Text("Notifications from Rayon")
                switch permission {
                case .denied: Text("Turned off in System Settings.")
                case .notDetermined: Text("macOS asks once whether to allow them.")
                case nil: Text(verbatim: " ")
                default: Text("Allowed in System Settings.")
                }
            }
            // Back from System Settings, it may have changed.
            .task(id: controlActiveState) { await readPermission() }
        }

        private func readPermission() async {
            permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }

        private func askForPermission() {
            Task {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                await readPermission()
            }
        }

        private func openSystemSettings() {
            let id = Bundle.main.bundleIdentifier ?? ""
            guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
            NSWorkspace.shared.open(url)
        }
    }
#endif
