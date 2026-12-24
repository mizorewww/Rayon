//
//  DiagnosticsSettings.swift
//  Rayon
//
//  Settings › About › Diagnostics & Usage, the sheet that shows what is
//  sent, the bundled privacy policy and the one-time notice on Home. Shared
//  by both platforms; docs/telemetry.md §4.6 is the design.
//

import RayonModule
import SwiftUI

/// The level slider and what it means, on this device only.
struct DiagnosticsSettings: View {
    @State private var showsReports = false
    @State private var showsPolicy = false
    /// The names of its two ends take their part of it.
    @ScaledMetric private var sliderWidth: CGFloat = 260

    private var telemetry: Telemetry {
        .shared
    }

    var body: some View {
        let level = telemetry.level
        LabeledContent {
            Slider(
                value: Binding(
                    get: { Double(telemetry.level.rawValue) },
                    set: { value in
                        let chosen = TelemetryLevel(rawValue: Int(value.rounded())) ?? .off
                        if chosen != telemetry.choice { telemetry.setLevel(chosen) }
                    }
                ),
                in: 0 ... 3,
                step: 1
            ) {
                Text("Diagnostics & Usage")
            } minimumValueLabel: {
                Text("Off").fixedSize()
            } maximumValueLabel: {
                Text("Detailed").fixedSize()
            }
            .labelsHidden()
            .accessibilityValue(level.title)
            .frame(minWidth: 180, maxWidth: sliderWidth)
        } label: {
            Text(level.title)
            Text("\(level.summary) This setting applies to this device only.")
        }
        LabeledContent {
            HStack {
                Button("Privacy Policy…") { showsPolicy = true }
                Button("View What's Sent…") { showsReports = true }
            }
            #if os(iOS)
            // A form row taps every plain button in it at once.
            .buttonStyle(.borderless)
            #endif
        } label: {
            Text("Privacy")
            Text("Never sent: server addresses, usernames, keys, commands, files or terminal content.")
        }
        .sheet(isPresented: $showsReports) { TelemetryReportsSheet() }
        .sheet(isPresented: $showsPolicy) { PrivacyPolicySheet() }
    }
}

/// The pending reports and the last one sent, exactly as they go out.
struct TelemetryReportsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pending: [TelemetryReport] = []
    @State private var lastSent: TelemetryReport?
    @State private var json = "[]"

    private var lead: String {
        let waiting = lastSent == nil
            ? String(localized: "\(pending.count) reports waiting.")
            : String(localized: "\(pending.count) reports waiting, then the last one sent.")
        return Telemetry.sendingAllowed ? waiting : waiting + " " + String(localized: "This build does not send them.")
    }

    var body: some View {
        ScrollView {
            Text(json)
                .font(.rxCode)
                .foregroundStyle(.rxInkSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RX.Space.s4)
        }
        .scrollContentBackground(.hidden)
        .rxCardChrome(radius: RX.Radius.lg)
        #if os(iOS)
            .padding(RX.Space.s4)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: actionsPlacement) {
                ShareLink(item: json, preview: SharePreview("Rayon telemetry reports"))
                Button("Delete Pending Reports", role: .destructive) {
                    Task {
                        await Telemetry.shared.deletePendingReports()
                        await load()
                    }
                }
                .disabled(pending.isEmpty)
                Button("Reset Activity History") {
                    Task { await Telemetry.shared.resetActivityHistory() }
                }
                .help("Forget the days Rayon was used, which only leave this device as a count.")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .modalSheet("What's Sent", subtitle: lead, width: 720, height: 460)
        .task { await load() }
    }

    /// On iOS a menu: as buttons they push out the title and Done.
    private var actionsPlacement: ToolbarItemPlacement {
        #if os(macOS)
            .automatic
        #else
            .secondaryAction
        #endif
    }

    private func load() async {
        let loadedPending = await Telemetry.shared.pendingReports()
        let loadedLastSent = await Telemetry.shared.lastSentReport()
        pending = loadedPending
        lastSent = loadedLastSent
        json = Telemetry.json(loadedPending + (loadedLastSent.map { [$0] } ?? []))
    }
}

/// The privacy policy bundled per language, shown in the app as FlowDown
/// shows its own. The files are not in .lproj folders: those would mark the
/// app as localized and turn the system's menus Chinese around English rows.
struct PrivacyPolicySheet: View {
    @Environment(\.dismiss) private var dismiss

    /// A heading, a list item or a paragraph of the policy.
    struct Block: Identifiable, Sendable {
        enum Kind: Sendable {
            case heading(level: Int)
            case listItem
            case paragraph
        }

        let id: Int
        let kind: Kind
        let text: AttributedString
    }

    /// The folder of this platform's policies: only the Mac has UU Remote.
    #if os(macOS)
        private nonisolated static let folder = "Privacy"
    #else
        private nonisolated static let folder = "Privacy-iOS"
    #endif

    @State private var blocks: [Block] = []

    nonisolated static func load() -> [Block] {
        let language = Bundle.preferredLocalizations(from: ["en", "zh-Hans", "zh-Hant", "ja", "fr", "es"], forPreferences: Locale.preferredLanguages).first ?? "en"
        guard let url = Bundle.main.url(forResource: "PrivacyPolicy-\(language)", withExtension: "md", subdirectory: folder),
              let markdown = try? String(contentsOf: url, encoding: .utf8),
              let document = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full))
        else { return [Block(id: 0, kind: .paragraph, text: AttributedString(localized: "The privacy policy could not be loaded."))] }
        // Text draws a block's inline styles but not the blocks themselves:
        // they are runs that share one presentation intent, laid out here.
        return document.runs[\.presentationIntent].enumerated().map { index, run in
            let (intent, range) = run
            var kind = Block.Kind.paragraph
            for component in intent?.components ?? [] {
                switch component.kind {
                case let .header(level): kind = .heading(level: level)
                case .listItem: kind = .listItem
                default: break
                }
            }
            return Block(id: index, kind: kind, text: AttributedString(document[range]))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case let .heading(level):
                        Text(block.text)
                            .font(level == 1 ? .title2.bold() : .title3.weight(.semibold))
                            .foregroundStyle(.rxInk)
                            .padding(.top, level == 1 ? 0 : RX.Space.s2)
                    case .listItem:
                        HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                            Text(verbatim: "•")
                            Text(block.text)
                        }
                        .padding(.leading, RX.Space.s2)
                    case .paragraph:
                        Text(block.text)
                    }
                }
            }
            .font(.rxBody)
            .foregroundStyle(.rxInkSecondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RX.Space.s4)
        }
        .scrollContentBackground(.hidden)
        .rxCardChrome(radius: RX.Radius.lg)
        #if os(iOS)
            .padding(RX.Space.s4)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .modalSheet("Privacy Policy", width: 580, height: 460)
        .task {
            if blocks.isEmpty {
                blocks = await Task.detached(priority: .userInitiated) { Self.load() }.value
            }
        }
    }
}

/// Shown once, inline on Home: never a sheet that blocks work, never again
/// once answered. In the EEA, the UK and Switzerland nothing is sent until a
/// choice, and closing the card is "Don't Share".
struct TelemetryNoticeCard: View {
    @State private var showsSettings = false
    @State private var showsPolicy = false

    private var telemetry: Telemetry {
        .shared
    }

    var body: some View {
        Group {
            if telemetry.showsNotice {
                card
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.rxMove, value: telemetry.showsNotice)
        .sheet(isPresented: $showsPolicy) { PrivacyPolicySheet() }
        #if os(iOS)
            .sheet(isPresented: $showsSettings) {
                Form {
                    DiagnosticsSettings()
                }
                .formStyle(.grouped)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            telemetry.markNoticeShown()
                            showsSettings = false
                        }
                    }
                }
                .editorSheet("Diagnostics & Usage")
                .presentationDetents([.medium])
            }
        #endif
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RX.Space.s2) {
            HStack(alignment: .firstTextBaseline) {
                Label("Diagnostics & Usage", systemImage: "chart.bar.doc.horizontal")
                    .font(.rxBody.weight(.semibold))
                    .foregroundStyle(.rxInk)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.rxInkSecondary)
                }
                .buttonStyle(.smallSymbol)
                .accessibilityLabel("Dismiss")
            }
            Text("Rayon sends anonymous crash reports and feature counts to help fix bugs. It never sends your servers, usernames or terminal content.")
                .font(.subheadline)
                .foregroundStyle(.rxInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if telemetry.region == .china {
                Button("Read the Privacy Policy") { showsPolicy = true }
                    .buttonStyle(.borderless)
            }
            HStack(spacing: RX.Space.s2) {
                if telemetry.asksForConsent {
                    Button("Share Anonymous Data") { telemetry.setLevel(.usage) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Don't Share") { telemetry.setLevel(.off) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Spacer()
                    Button("Settings…") { openSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("OK") { telemetry.markNoticeShown() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: 460)
        .rxCard(padding: RX.Space.s3)
    }

    private func dismiss() {
        if telemetry.asksForConsent {
            telemetry.setLevel(.off)
        } else {
            telemetry.markNoticeShown()
        }
    }

    private func openSettings() {
        #if os(macOS)
            telemetry.markNoticeShown()
            AppRouter.shared.openSettings(SettingsCategory.about)
        #else
            showsSettings = true
        #endif
    }
}
