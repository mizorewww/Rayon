//
//  TerminalChrome.swift
//  Rayon
//
//  Shared Terminal UI components across macOS and iOS: snap preview & drop
//  delegates, dark-harmonized scrollback find bar, disconnected banner, inline
//  snippet drawer/sheet, and live endpoint/monitor status bar.
//

import MachineStatusView
import RayonDesign
import RayonModule
import RayonTerminal
import SwiftUI
import UniformTypeIdentifiers

extension TerminalContext {
    /// What a tab or sidebar row calls the terminal: the title its shell set,
    /// else its place among its host's terminals, when there are several.
    func tabTitle(number: Int?) -> String {
        if !navigationSubtitle.isEmpty { return navigationSubtitle }
        if let number { return String(localized: "Terminal \(number)") }
        return remoteType == .machine ? String(localized: "Terminal") : displayName
    }
}

// MARK: - Snap Preview & Drop Delegates

struct TerminalSnapPreviewOverlay: View {
    let zone: TerminalSnapZone
    let containerSize: CGSize

    var body: some View {
        let rect = zone.previewRect(in: containerSize)
        ZStack {
            RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                .fill(Color.rxAccent.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxAccent.opacity(0.85), lineWidth: 2)
                )
            Label(zone.title, systemImage: zone.systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.rxAccent.opacity(0.9)))
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .animation(.rxQuick, value: zone)
    }
}

struct TerminalSnapDropDelegate: DropDelegate {
    let containerSize: CGSize
    var enabled = true
    @Binding var draggedTabID: TerminalContext.ID?
    @Binding var activeSnapZone: TerminalSnapZone?
    let onPerformSnap: (TerminalContext.ID, TerminalSnapZone) -> Void

    func validateDrop(info _: DropInfo) -> Bool {
        enabled && draggedTabID != nil
    }

    func dropEntered(info: DropInfo) {
        updateZone(for: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updateZone(for: info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info _: DropInfo) {
        activeSnapZone = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let zone = TerminalSnapZone.zone(at: info.location, in: containerSize)
        activeSnapZone = nil
        guard let id = draggedTabID else { return false }
        draggedTabID = nil
        onPerformSnap(id, zone)
        return true
    }

    private func updateZone(for point: CGPoint) {
        guard enabled, draggedTabID != nil else {
            activeSnapZone = nil
            return
        }
        let next = TerminalSnapZone.zone(at: point, in: containerSize)
        if activeSnapZone != next {
            activeSnapZone = next
        }
    }
}

struct TerminalTabDropDelegate: DropDelegate {
    let targetID: TerminalContext.ID
    @Binding var draggedID: TerminalContext.ID?

    func dropEntered(info _: DropInfo) {
        guard let draggedID, draggedID != targetID else { return }
        // A tab keeps to its own host's list.
        let sessions = TerminalManager.shared.sessionContexts
        guard let dragged = sessions.first(where: { $0.id == draggedID }),
              dragged.tabSiblings.contains(where: { $0.id == targetID })
        else { return }
        withAnimation(.rxMove) {
            TerminalManager.shared.moveSession(fromID: draggedID, toID: targetID)
        }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        draggedID = nil
        return true
    }
}

// MARK: - Disconnected Banner & Find Bar

struct TerminalDisconnectedBanner: View {
    @ObservedObject var target: TerminalContext

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Image(systemName: "bolt.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.rxWarning)
            Text("Connection closed")
                .foregroundStyle(.rxInk)
            Spacer()
            Button("Reconnect") {
                target.reconnect()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .font(.subheadline)
        .padding(.horizontal, RX.Space.s3)
        .frame(height: 36)
        .background(Color.rxSurface)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Dark-harmonized scrollback find bar sitting directly above the terminal surface.
struct TerminalFindBar: View {
    @ObservedObject var context: TerminalContext
    @Binding var query: String
    @Binding var isPresented: Bool
    var focusTrigger: FocusState<Bool>.Binding?
    var onDismissRestoreFocus: (() -> Void)?

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
            field
            if !query.isEmpty {
                Button {
                    context.termInterface.showNextMatch(backwards: true)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .help("Previous Match")
                .accessibilityLabel("Previous Match")

                Button {
                    context.termInterface.showNextMatch()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
                .keyboardShortcut("g", modifiers: .command)
                .help("Next Match")
                .accessibilityLabel("Next Match")
            }
            Button {
                withAnimation(.rxQuick) { isPresented = false }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Find")
        }
        .padding(.horizontal, RX.Space.s3)
        .frame(height: 36)
        .background(Color.rxTerminalBackground.opacity(0.96))
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .bottom) {
            Color.white.opacity(0.12).frame(height: 1)
        }
        .onAppear {
            if let focusTrigger {
                DispatchQueue.main.async { focusTrigger.wrappedValue = true }
            }
        }
        .onDisappear {
            context.termInterface.endSearch()
            query = ""
            onDismissRestoreFocus?()
        }
    }

    @ViewBuilder private var field: some View {
        let base = TextField("Find in terminal output…", text: $query)
            .textFieldStyle(.plain)
            .font(.callout)
            .foregroundStyle(.white)
            .autocorrectionDisabled()
            .onSubmit { context.termInterface.showNextMatch() }
            .onChange(of: query) { context.termInterface.search($0) }
        #if os(macOS)
            if let focusTrigger {
                base
                    .focused(focusTrigger)
                    .onExitCommand { withAnimation(.rxQuick) { isPresented = false } }
            } else {
                base
            }
        #else
            if let focusTrigger {
                base
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused(focusTrigger)
            } else {
                base
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
            }
        #endif
    }
}

// MARK: - Snippets Panel

/// Saved snippets drawer (macOS & iPad) or sheet (iPhone). Uses an inline filter
/// field when docked beside the terminal so opening the drawer never injects a
/// search field into the main window's toolbar.
struct TerminalSnippetPanel: View {
    @ObservedObject var context: TerminalContext
    var inSheet = false
    var onOpenSnippetsManager: (() -> Void)?
    let onClose: () -> Void

    private var store: RayonStore { .shared }
    @State private var filter = ""

    private var snippets: [RDSnippet] {
        store.snippets(matching: filter)
    }

    var body: some View {
        if inSheet {
            list
                .searchable(text: $filter, prompt: "Filter snippets")
                .navigationTitle("Snippets")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose)
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Snippets")
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Snippets")
                }
                .padding(.horizontal, RX.Space.s3)
                .frame(height: 36)
                Hairline()
                HStack(spacing: RX.Space.s2) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filter snippets", text: $filter)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    if !filter.isEmpty {
                        Button {
                            filter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, RX.Space.s3)
                .padding(.vertical, 6)
                .background(Color.rxSurfaceSunken)
                Hairline()
                list
            }
            .rxCardChrome()
        }
    }

    @ViewBuilder private var list: some View {
        if snippets.isEmpty {
            VStack(spacing: RX.Space.s2) {
                Text(store.snippets.isEmpty ? "No snippets saved" : "No matches")
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
                if store.snippets.isEmpty, let onOpenSnippetsManager {
                    Button("Open Snippets", action: onOpenSnippetsManager)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: RX.Space.s2) {
                    ForEach(snippets) { snippet in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(snippet.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.rxInk)
                                    .lineLimit(1)
                                Spacer()
                                Button("Insert") {
                                    context.insertBuffer(snippet.code)
                                    if inSheet { onClose() }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(context.closed)
                                Button("Run") {
                                    let code = snippet.code.hasSuffix("\n") ? snippet.code : snippet.code + "\n"
                                    context.insertBuffer(code)
                                    if inSheet { onClose() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(context.closed)
                            }
                            Text(snippet.code.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.rxCode)
                                .foregroundStyle(.rxInkSecondary)
                                .lineLimit(2)
                        }
                        .padding(RX.Space.s2)
                        .background(
                            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                    }
                }
                .padding(RX.Space.s2)
            }
        }
    }
}

// MARK: - Status Bar

struct TerminalStatusBar: View {
    @ObservedObject var context: TerminalContext
    @ObservedObject private var monitors = MonitorCenter.shared
    @AppSetting(AppSettings.serverRedaction) private var redaction

    var body: some View {
        HStack(spacing: RX.Space.s4) {
            RedactableText(context.endpointDescription, redacted: redaction != .none)
                .font(.rxCode)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: RX.Space.s2)
            if let session = monitors.session(for: context.machine.id) {
                LiveFigures(session: session)
            }
        }
        #if os(macOS)
        .font(.subheadline.monospacedDigit())
        .frame(height: 32)
        #else
        .font(.caption2.monospacedDigit())
        .frame(height: 28)
        #endif
        .foregroundStyle(.rxInkSecondary)
        .padding(.horizontal, RX.Space.s1)
    }

    private struct LiveFigures: View {
        @ObservedObject var session: MonitorSession

        var body: some View {
            if session.status.hasData {
                Text("CPU \(RXFormat.percent(Double(session.status.processor.summary.sumUsed)))%")
                Text("Mem \(RXFormat.percent(session.status.memoryUsedPercent))%")
                Text("↓ \(RXFormat.rateString(Double(session.status.totalReceivePerSecond))) ↑ \(RXFormat.rateString(Double(session.status.totalTransmitPerSecond)))")
            }
        }
    }
}
