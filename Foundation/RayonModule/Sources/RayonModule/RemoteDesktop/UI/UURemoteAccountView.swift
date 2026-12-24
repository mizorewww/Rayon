//
//  UURemoteAccountView.swift
//  RayonModule
//
//  The shared NetEase UU Remote account surface: QR / SMS / token sign-in,
//  then the account, its devices (servers in the account's folder) and a
//  Remote Assistance quick-connect.
//

#if os(macOS)
    import RayonDesign
    import SwiftUI

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    /// A reusable UU Remote account form. Each host wraps it in its own
    /// chrome (sheet on iOS / settings-style sheet on macOS) and passes
    /// `onConnectDesktop` to route "Connect" into its session navigation;
    /// when omitted the view only creates the session in
    /// `RemoteDesktopManager`.
    public struct UURemoteAccountView: View {
        @ObservedObject private var account = UURemoteAccount.shared
        /// Called with the machine id to open a desktop session on.
        public var onConnectDesktop: ((RDMachine.ID) -> Void)?
        /// Called with the machine id to open a terminal on; nil hides Terminal.
        public var onOpenTerminal: ((RDMachine.ID) -> Void)?

        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var loginMode: LoginMode = .qr
        @State private var phoneCountry = "+86"
        @State private var phoneNumber = ""
        @State private var smsCode = ""
        @State private var tokenDraft = ""
        @State private var assistID = ""
        @State private var assistCode = ""
        @State private var busyAction = ""
        @State private var infoLine = ""
        @ScaledMetric private var stepSize: CGFloat = 18
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        public init(onConnectDesktop: ((RDMachine.ID) -> Void)? = nil, onOpenTerminal: ((RDMachine.ID) -> Void)? = nil) {
            self.onConnectDesktop = onConnectDesktop
            self.onOpenTerminal = onOpenTerminal
        }

        enum LoginMode: String, CaseIterable {
            case qr = "QR Code"
            case sms = "SMS"
            case token = "Token"

            var title: LocalizedStringResource {
                switch self {
                case .qr: .init("QR Code", bundle: .module)
                case .sms: .init("SMS", bundle: .module)
                case .token: .init("Token", bundle: .module)
                }
            }
        }

        public var body: some View {
            Form {
                if account.isLoggedIn {
                    accountSection
                    devicesSection
                    assistSection
                } else {
                    signInSection
                }
                if !infoLine.isEmpty {
                    Text(infoLine)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .rxFormButtons()
            .task(id: account.isLoggedIn) {
                if account.isLoggedIn, account.devices.isEmpty {
                    try? await account.refreshDevices()
                }
            }
        }

        // MARK: - Signed in

        private var accountSection: some View {
            Section {
                LabeledContent {
                    Button(.init("Sign Out", bundle: .module), role: .destructive) { account.logout() }
                } label: {
                    Text(account.nickname.isEmpty ? String(localized: "UU Remote account", bundle: .module) : account.nickname)
                    Text("Signed in", bundle: .module)
                }
            }
        }

        /// The devices, which are servers in the account's folder.
        private var devicesSection: some View {
            Section {
                ForEach(account.desktopDevices, id: \.deviceID) { device in
                    deviceRow(device)
                }
                if account.removedDeviceCount > 0 {
                    LabeledContent {
                        Button(.init("Show Again", bundle: .module)) { account.restoreRemovedDevices() }
                    } label: {
                        Text("Deleted from Rayon: \(account.removedDeviceCount) devices. They stay on the account.", bundle: .module)
                    }
                }
                if let failure = account.refreshError {
                    Text(failure)
                        .foregroundStyle(Color.rxDanger)
                } else if account.desktopDevices.isEmpty {
                    Text("No desktop devices on this account yet. Install UU Remote on a computer and sign in there with the same account.", bundle: .module)
                        .foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Devices", bundle: .module)
                    Spacer()
                    Button {
                        run("refreshing") { try await account.refreshDevices() }
                    } label: {
                        Label(.init("Refresh", bundle: .module), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(busyAction == "refreshing")
                }
            } footer: {
                Text("They are servers in the \"\(account.folder()?.name ?? "UU Remote")\" folder, kept up to date with the account.", bundle: .module)
            }
        }

        private func deviceRow(_ device: UUDeviceInfo) -> some View {
            LabeledContent {
                HStack(spacing: RX.Space.s2) {
                    if let onOpenTerminal {
                        Button(.init("Terminal", bundle: .module)) { onOpenTerminal(account.upsertMachine(for: device).id) }
                    }
                    Button(.init("Desktop", bundle: .module)) { connect(to: device) }
                }
                .disabled(!device.isOnline)
            } label: {
                HStack(spacing: RX.Space.s2) {
                    StatusDot(device.isOnline ? .success : .off, size: .small)
                    RedactableText(device.alias.isEmpty ? device.deviceID : device.alias, redacted: redaction == .all)
                        .lineLimit(1)
                }
                Text("\(UUDeviceInfo.platformName(device.platform)) · \(device.isOnline ? String(localized: "Online", bundle: .module) : String(localized: "Offline", bundle: .module))", bundle: .module)
            }
        }

        private var assistSection: some View {
            Section {
                FormField(.init("Connect ID", bundle: .module), text: $assistID, code: true)
                FormField(.init("Code", bundle: .module), text: $assistCode, secure: true, code: true)
                HStack {
                    Spacer()
                    Button(.init("Join", bundle: .module)) { connectAssist() }
                        .disabled(assistID.trimmingCharacters(in: .whitespaces).isEmpty || busyAction == "assist")
                }
            } header: {
                Text("Remote Assistance", bundle: .module)
            } footer: {
                Text("Join someone's screen with the Connect ID and code their UU Remote shows.", bundle: .module)
            }
        }

        // MARK: - Signing in

        private var signInSection: some View {
            Section {
                Picker(.init("Sign in with", bundle: .module), selection: $loginMode) {
                    ForEach(LoginMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .rxSegmentedPicker()
                .labelsHidden()
                switch loginMode {
                case .qr: qrFields
                case .sms: smsFields
                case .token: tokenFields
                }
                if let error = account.loginError {
                    Text(error)
                        .foregroundStyle(Color.rxDanger)
                }
            } footer: {
                // The host's chrome names UU Remote; this says what signing in does.
                Text("Sign in, and the account's computers appear as servers in a folder of their own, kept up to date.", bundle: .module)
            }
        }

        /// The code is made as soon as it is shown, and made again when it expires.
        private var qrFields: some View {
            // Large text gets no room beside the code.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RX.Space.s4))
                : AnyLayout(HStackLayout(alignment: .top, spacing: RX.Space.s5))
            return layout {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Color.white)
                    if let data = account.qrImageData, let image = RemoteDesktopImage(data: data) {
                        Image(rxImage: image)
                            .resizable()
                            .interpolation(.none)
                            .padding(10)
                            .opacity(account.qrLoginState == .expired ? 0.15 : 1)
                    } else {
                        ProgressView()
                    }
                    if account.qrLoginState == .expired {
                        Button(.init("Refresh Code", bundle: .module)) { generateQR() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .frame(width: 180, height: 180)
                VStack(alignment: .leading, spacing: RX.Space.s2) {
                    step(1, .init("Open UU Remote on your phone.", bundle: .module))
                    step(2, .init("Tap Scan, and point it at this code.", bundle: .module))
                    step(3, .init("Confirm the sign-in on the phone.", bundle: .module))
                    Spacer(minLength: RX.Space.s2)
                    HStack(spacing: RX.Space.s2) {
                        if account.qrLoginState == .scanned || account.qrLoginState == .confirmed {
                            ProgressView().controlSize(.small)
                        }
                        Text(qrStatus)
                            .font(.rxHelp)
                            .foregroundStyle(Color.rxInkSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
            }
            .onAppear {
                if account.qrImageData == nil || account.qrLoginState == .idle { generateQR() }
            }
        }

        private var qrStatus: String {
            switch account.qrLoginState {
            case .idle, .generating: String(localized: "Making a code…", bundle: .module)
            case .waiting: String(localized: "Waiting for the scan.", bundle: .module)
            case .scanned: String(localized: "Scanned. Confirm on the phone.", bundle: .module)
            case .confirmed: String(localized: "Signing in…", bundle: .module)
            case .expired: String(localized: "The code expired.", bundle: .module)
            case let .failed(reason): reason
            }
        }

        private func step(_ number: Int, _ text: LocalizedStringResource) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                Text(verbatim: "\(number)")
                    .font(.rxHelp.weight(.semibold))
                    .foregroundStyle(Color.rxOnAccent)
                    .frame(width: stepSize, height: stepSize)
                    .background(Circle().fill(Color.rxAccent))
                Text(text)
                    .font(.rxBody)
                    .foregroundStyle(Color.rxInk)
            }
        }

        private func generateQR() {
            run("qr") { _ = try await account.startQRLogin() }
        }

        @ViewBuilder private var smsFields: some View {
            FormField(.init("Country code", bundle: .module), text: $phoneCountry, prompt: Text(verbatim: "+86"), code: true)
            FormField(.init("Phone number", bundle: .module), text: $phoneNumber, code: true)
                #if os(iOS)
                .keyboardType(.phonePad)
                #endif
            FormField(.init("Code from the SMS", bundle: .module), text: $smsCode, code: true)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            HStack {
                Spacer()
                Button(busyAction == "sms-send" ? LocalizedStringResource("Sending…", bundle: .module) : LocalizedStringResource("Send Code", bundle: .module)) {
                    run("sms-send") {
                        try await account.sendSMSCode(countryCode: phoneCountry, mobile: phoneNumber)
                        infoLine = String(localized: "A code was sent to \(phoneCountry) \(phoneNumber).", bundle: .module)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(phoneNumber.isEmpty || busyAction == "sms-send")
                Button(.init("Sign In", bundle: .module)) {
                    run("sms-login") {
                        try await account.loginBySMS(countryCode: phoneCountry, mobile: phoneNumber, code: smsCode)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(smsCode.isEmpty || busyAction == "sms-login")
            }
        }

        @ViewBuilder private var tokenFields: some View {
            FormField(.init("Access token", bundle: .module), text: $tokenDraft, secure: true, code: true)
            HStack {
                Text("For an access token you already have; most people sign in with the QR code.", bundle: .module)
                    .font(.rxHelp)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(.init("Sign In", bundle: .module)) {
                    run("token") { try await account.importToken(tokenDraft) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(tokenDraft.isEmpty || busyAction == "token")
            }
        }

        // MARK: - Actions

        private func run(_ tag: String, _ work: @escaping () async throws -> Void) {
            busyAction = tag
            infoLine = ""
            Task { @MainActor in
                defer { busyAction = "" }
                do {
                    try await work()
                } catch {
                    infoLine = error.localizedDescription
                }
            }
        }

        private func connect(to device: UUDeviceInfo) {
            openDesktop(on: account.upsertMachine(for: device))
        }

        private func connectAssist() {
            let id = assistID.replacingOccurrences(of: " ", with: "")
            var machine = RDMachine(
                remoteAddress: id,
                remotePort: "22",
                name: String(localized: "Assist \(id)", bundle: .module),
                // Not the account's folder: a refresh would treat it as a device.
                comment: String(localized: "UU Remote assistance session", bundle: .module)
            )
            machine.remoteDesktopProtocol = .uuRemote
            machine.transport = .uuRemote
            machine.uuAssistID = id
            machine.uuAssistCode = assistCode
            machine = upsertMachine(machine)
            openDesktop(on: machine)
        }

        /// Inserts the machine into the store, or reuses an existing machine
        /// already bound to the same UU device / assist id.
        private func upsertMachine(_ machine: RDMachine) -> RDMachine {
            let store = RayonStore.shared
            if !machine.uuDeviceID.isEmpty,
               let existing = store.machines.first(where: { $0.uuDeviceID == machine.uuDeviceID })
            {
                return existing
            }
            if !machine.uuAssistID.isEmpty,
               let existing = store.machines.first(where: { $0.uuAssistID == machine.uuAssistID })
            {
                return existing
            }
            store.save(machine)
            return machine
        }

        private func openDesktop(on machine: RDMachine) {
            if let onConnectDesktop {
                onConnectDesktop(machine.id)
            } else {
                RemoteDesktopManager.shared.begin(for: machine.id)
            }
        }
    }

    /// Platform image alias for QR-code data.
    #if canImport(UIKit)
        typealias RemoteDesktopImage = UIImage
        private extension Image {
            init(rxImage: RemoteDesktopImage) { self.init(uiImage: rxImage) }
        }
    #elseif canImport(AppKit)
        typealias RemoteDesktopImage = NSImage
        private extension Image {
            init(rxImage: RemoteDesktopImage) { self.init(nsImage: rxImage) }
        }
    #endif
#endif
