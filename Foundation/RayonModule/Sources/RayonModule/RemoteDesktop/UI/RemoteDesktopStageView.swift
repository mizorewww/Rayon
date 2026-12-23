//
//  RemoteDesktopStageView.swift
//  RayonModule
//
//  The remote-desktop stage shared by the macOS session page and the iOS
//  modal: the canvas, a control bar, and the status overlays for
//  connecting / closed / failed phases.
//

import RayonDesign
import RoyalVNCKit
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// A key-combination entry in the stage's Special Keys menu: the strokes
/// are replayed verbatim (modifier down, key click, modifiers up).
public struct RemoteDesktopKeyStroke: Sendable {
    public let keyCode: UInt16
    public let keySym: UInt32?
    public let characters: String
    public let isDown: Bool

    public init(keyCode: UInt16, keySym: UInt32?, characters: String = "", isDown: Bool) {
        self.keyCode = keyCode
        self.keySym = keySym
        self.characters = characters
        self.isDown = isDown
    }

    func with(isDown: Bool) -> RemoteDesktopKeyStroke {
        RemoteDesktopKeyStroke(keyCode: keyCode, keySym: keySym, characters: characters, isDown: isDown)
    }
}

/// Special-key sequences encoded as Carbon keycodes (macOS targets) plus
/// RoyalVNCKit X11 KeySyms (VNC). Windows UU targets get the Carbon codes
/// translated by the driver.
public enum RemoteDesktopSpecialKeys {
    public static let escape = RemoteDesktopKeyStroke(keyCode: 53, keySym: VNCKeyCode.escape.rawValue, isDown: true)
    public static let tab = RemoteDesktopKeyStroke(keyCode: 48, keySym: VNCKeyCode.tab.rawValue, isDown: true)
    public static let backspace = RemoteDesktopKeyStroke(keyCode: 51, keySym: VNCKeyCode.delete.rawValue, isDown: true)
    public static let `return` = RemoteDesktopKeyStroke(keyCode: 36, keySym: VNCKeyCode.return.rawValue, isDown: true)
    public static let deleteForward = RemoteDesktopKeyStroke(keyCode: 117, keySym: VNCKeyCode.forwardDelete.rawValue, isDown: true)
    public static let insert = RemoteDesktopKeyStroke(keyCode: 114, keySym: VNCKeyCode.insert.rawValue, isDown: true)
    public static let home = RemoteDesktopKeyStroke(keyCode: 115, keySym: VNCKeyCode.home.rawValue, isDown: true)
    public static let end = RemoteDesktopKeyStroke(keyCode: 119, keySym: VNCKeyCode.end.rawValue, isDown: true)
    public static let pageUp = RemoteDesktopKeyStroke(keyCode: 116, keySym: VNCKeyCode.pageUp.rawValue, isDown: true)
    public static let pageDown = RemoteDesktopKeyStroke(keyCode: 121, keySym: VNCKeyCode.pageDown.rawValue, isDown: true)
    public static let left = RemoteDesktopKeyStroke(keyCode: 123, keySym: VNCKeyCode.leftArrow.rawValue, isDown: true)
    public static let up = RemoteDesktopKeyStroke(keyCode: 126, keySym: VNCKeyCode.upArrow.rawValue, isDown: true)
    public static let right = RemoteDesktopKeyStroke(keyCode: 124, keySym: VNCKeyCode.rightArrow.rawValue, isDown: true)
    public static let down = RemoteDesktopKeyStroke(keyCode: 125, keySym: VNCKeyCode.downArrow.rawValue, isDown: true)

    public static let control = RemoteDesktopKeyStroke(keyCode: 59, keySym: VNCKeyCode.control.rawValue, isDown: true)
    public static let shift = RemoteDesktopKeyStroke(keyCode: 56, keySym: VNCKeyCode.shift.rawValue, isDown: true)
    public static let alt = RemoteDesktopKeyStroke(keyCode: 58, keySym: VNCKeyCode.option.rawValue, isDown: true)
    public static let `super` = RemoteDesktopKeyStroke(keyCode: 55, keySym: VNCKeyCode.command.rawValue, isDown: true)

    public static func functionKey(_ n: Int) -> RemoteDesktopKeyStroke {
        let codes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        guard n >= 1, n <= 12 else {
            return RemoteDesktopKeyStroke(keyCode: 0, keySym: nil, isDown: true)
        }
        return RemoteDesktopKeyStroke(keyCode: codes[n - 1], keySym: VNCKeyCode.f1.rawValue + UInt32(n - 1), isDown: true)
    }

    public static var ctrlAltDelete: [RemoteDesktopKeyStroke] {
        combo([control, alt], deleteForward)
    }

    static var combinations: [(title: String, strokes: [RemoteDesktopKeyStroke])] {
        [
            (String(localized: "Ctrl+Alt+Del", bundle: .module), ctrlAltDelete),
            (String(localized: "Ctrl+Shift+Esc", bundle: .module), combo([control, shift], escape)),
            (String(localized: "Alt+Tab", bundle: .module), combo([alt], tab)),
            (String(localized: "Alt+F4", bundle: .module), combo([alt], functionKey(4))),
            (String(localized: "Cmd+Tab", bundle: .module), combo([`super`], tab)),
            (String(localized: "Cmd+Space", bundle: .module), combo([`super`], RemoteDesktopKeyStroke(keyCode: 49, keySym: VNCKeyCode.space.rawValue, characters: " ", isDown: true))),
        ]
    }

    public static func click(_ key: RemoteDesktopKeyStroke) -> [RemoteDesktopKeyStroke] {
        [key, key.with(isDown: false)]
    }

    public static func combo(_ modifiers: [RemoteDesktopKeyStroke], _ key: RemoteDesktopKeyStroke) -> [RemoteDesktopKeyStroke] {
        modifiers + click(key) + modifiers.reversed().map { $0.with(isDown: false) }
    }
}

/// The stage: a remote canvas plus a top control bar.
public struct RemoteDesktopStageView: View {
    @ObservedObject public var session: RemoteDesktopSession
    public var onClose: (() -> Void)?

    @State private var keyboardRequests = 0
    @State private var showsTextInput = false
    @State private var textDraft = ""
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var gestureHintShown = false
    @State private var officialAppInstalled = false
    @AppSetting(AppSettings.remoteDesktopTouchMode) private var touchMode
    @AppSetting(AppSettings.serverRedaction) private var redaction
    @State private var stagePixels = CGSize(width: 1920, height: 1080)
    @Environment(\.displayScale) private var displayScale

    public init(session: RemoteDesktopSession, onClose: (() -> Void)? = nil) {
        self.session = session
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            controlBar
            ZStack { canvasLayer }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .background {
                    GeometryReader { proxy in
                        Color.clear.onAppear { measure(proxy.size) }
                            .onChange(of: proxy.size) { measure($0) }
                    }
                }
        }
        .background(Color.black.ignoresSafeArea())
        .onChange(of: session.notice) { notice in
            if let notice { flash(notice.text, for: 4) }
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
        #if os(iOS)
            .onAppear {
                if session.protocolType == .uuRemote { officialAppInstalled = UULocalBridge.officialAppInstalled }
            }
        #endif
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.rxCaption)
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
            .onChange(of: session.phase == .connected) { connected in
                guard connected, !gestureHintShown else { return }
                gestureHintShown = true
                showGestureHint()
            }
        #endif
    }

    // MARK: - Canvas + status overlays

    @ViewBuilder private var canvasLayer: some View {
        RemoteDesktopCanvas(session: session, keyboardRequests: keyboardRequests, touchMode: touchMode)
        switch session.phase {
        case .connected:
            EmptyView()
        case .idle:
            statusOverlay(symbol: "display", title: .init("Ready", bundle: .module), detail: session.statusHint)
        case let .connecting(detail):
            statusOverlay(
                symbol: "arrow.triangle.2.circlepath",
                title: .init("Connecting", bundle: .module),
                detail: session.statusHint.isEmpty ? detail : session.statusHint,
                spinning: true
            )
        case .authenticating:
            statusOverlay(
                symbol: "lock.shield",
                title: .init("Authenticating", bundle: .module),
                detail: session.statusHint,
                spinning: true
            )
        case let .closed(reason):
            statusOverlay(
                symbol: "display.trianglebadge.exclamationmark",
                title: .init("Session closed", bundle: .module),
                detail: reason ?? session.statusHint,
                reconnectable: true
            )
        case let .failed(message):
            statusOverlay(
                symbol: "exclamationmark.triangle",
                title: .init("Remote desktop failed", bundle: .module),
                detail: session.statusHint.isEmpty ? message : "\(message)\n\(session.statusHint)",
                reconnectable: true
            )
        }
    }

    @ViewBuilder
    private func statusOverlay(
        symbol: String,
        title: LocalizedStringResource,
        detail: String,
        spinning: Bool = false,
        reconnectable: Bool = false
    ) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                if spinning {
                    ProgressView()
                        .controlSize(.large)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.headline)
                if !detail.isEmpty {
                    Text(session.machine.message(detail, shownBy: redaction))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                if reconnectable {
                    Button(.init("Reconnect", bundle: .module)) { session.connect() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .foregroundStyle(.white)
        }
        .allowsHitTesting(true)
    }

    // MARK: - Control bar

    #if os(iOS) && !targetEnvironment(macCatalyst)
        static let barHeight: CGFloat = 56
        static let controlFont = Font.system(size: 17)
    #else
        static let barHeight: CGFloat = 34
        static let controlFont = Font.system(size: 13)
    #endif

    private var hasDisplayMenu: Bool {
        session.displays.count > 1 || session.canAddDisplays
    }

    private var controlBar: some View {
        HStack(spacing: 4) {
            #if os(iOS) && !targetEnvironment(macCatalyst)
                touchStatus
                Divider().frame(height: 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { touchControls }
                        .padding(.trailing, 12)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 16)
                    }
                )
                Divider().frame(height: 28)
                moreMenu
            #else
                desktopControls
                Spacer(minLength: 8)
                connectAction(stageStyled: true)
            #endif
            if let onClose {
                Button { onClose() } label: {
                    Label(.init("Close", bundle: .module), systemImage: "xmark.circle").stageControl()
                }
                .help(.init("Close this session", bundle: .module))
            }
        }
        .buttonStyle(.borderless)
        .font(Self.controlFont)
        .foregroundStyle(Color.rxInk)
        .padding(.horizontal, 10)
        .frame(height: Self.barHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.rxSurface)
        .overlay(alignment: .bottom) { Color.rxHairline.frame(height: 1) }
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
        private var touchStatus: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    StatusDot(session.phaseStatus)
                    Text(barTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.rxInk)
                        .lineLimit(1)
                }
                if session.viewOnly {
                    Label(.init("View only", bundle: .module), systemImage: "eye")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.rxAccent)
                        .lineLimit(1)
                } else if !metricsText.isEmpty {
                    Text(metricsText)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Color.rxInkSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 104, alignment: .leading)
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder private var touchControls: some View {
            keyboardButton(title: .init("Keyboard", bundle: .module))
            specialKeysMenu
            touchModeMenu
            typeTextButton(title: .init("Type", bundle: .module))
            clipboardMenu
        }

        private var moreMenu: some View {
            Menu {
                connectAction(stageStyled: false)
                refreshAction(stageStyled: false)
                Toggle(isOn: $session.viewOnly) {
                    Label(.init("View Only", bundle: .module), systemImage: "eye")
                }
                if hasDisplayMenu {
                    Menu { displayChoices } label: { Label(.init("Display", bundle: .module), systemImage: "rectangle.on.rectangle") }
                }
                if session.protocolType == .uuRemote {
                    Menu { qualityChoices } label: { Label(.init("Quality", bundle: .module), systemImage: "slider.horizontal.3") }
                    Menu { officialAppChoices } label: { Label(.init("UU Remote App", bundle: .module), systemImage: "pip") }
                }
                Section {
                    Button { showGestureHint(force: true) } label: { Label(.init("Touch Gestures", bundle: .module), systemImage: "hand.tap") }
                }
            } label: {
                Label(.init("More", bundle: .module), systemImage: "ellipsis.circle").stageControl()
            }
        }

        private func showGestureHint(force: Bool = false) {
            let shown = AppSettings.remoteDesktopGestureHintsShown.value
            guard force || shown < 3 else { return }
            if !force { AppSettings.remoteDesktopGestureHintsShown.set(shown + 1) }
            let hint = switch touchMode {
            case .trackpad: String(localized: "Drag to move the pointer · tap to click · two fingers to scroll or right-click · three fingers for the keyboard", bundle: .module)
            case .direct: String(localized: "Tap to click there · hold to right-click · two fingers to scroll · three fingers for the keyboard", bundle: .module)
            }
            flash(hint, for: 5)
        }
    #endif

    @ViewBuilder private var desktopControls: some View {
        HStack(spacing: 6) {
            StatusDot(session.phaseStatus)
            Text(barTitle)
                .font(.rxCaption)
                .foregroundStyle(Color.rxInkSecondary)
                .lineLimit(1)
        }
        Divider().frame(height: 16)
        if !metricsText.isEmpty {
            Text(metricsText)
                .font(.rxCaption)
                .foregroundStyle(Color.rxInkSecondary)
                .lineLimit(1)
            Divider().frame(height: 16)
        }
        if hasDisplayMenu {
            Menu { displayChoices } label: {
                Label(.init("Display", bundle: .module), systemImage: "rectangle.on.rectangle").stageControl()
            }
            .help(.init("Switch display", bundle: .module))
        }
        if session.protocolType == .uuRemote {
            Menu { qualityChoices } label: {
                Label(.init("Quality", bundle: .module), systemImage: "slider.horizontal.3").stageControl()
            }
            .help(.init("Frame rate and image quality", bundle: .module))
        }
        viewOnlyButton
        specialKeysMenu
        typeTextButton(title: .init("Type Text", bundle: .module))
        #if !targetEnvironment(macCatalyst)
            keyboardButton(title: .init("Software Keyboard", bundle: .module))
                .help(.init("Toggle the software keyboard", bundle: .module))
        #endif
        clipboardMenu
        refreshAction(stageStyled: true)
            .help(.init("Ask the host for a full refresh", bundle: .module))
        #if !targetEnvironment(macCatalyst)
            if session.protocolType == .uuRemote {
                Menu { officialAppChoices } label: {
                    Label(.init("Official App", bundle: .module), systemImage: "pip").stageControl()
                }
                .help(.init("Hand off to the official UU Remote app", bundle: .module))
            }
        #endif
    }

    /// Shows the remote desktop's name once connected, or the server's name
    /// while `statusOverlay` in the center of the stage already shows the phase.
    private var barTitle: String {
        if session.phase == .connected {
            return session.desktopName.isEmpty || redaction == .all ? session.phaseTitle : session.desktopName
        }
        let machine = session.machine
        return machine.name.isEmpty ? machine.message(machine.remoteAddress, shownBy: redaction) : machine.name(shownBy: redaction)
    }

    private var metricsText: String {
        guard session.phase == .connected else { return "" }
        var parts: [String] = []
        if session.fps > 0 { parts.append(String(localized: "\(session.fps) fps", bundle: .module)) }
        if let rtt = session.rttMs { parts.append(String(localized: "\(rtt) ms", bundle: .module)) }
        if let network = session.network {
            if let bits = network.bitsPerSecond { parts.append(Self.rate(bits)) }
            if let loss = network.lossPercent, loss >= 0.5 { parts.append(String(format: String(localized: "%.0f%% loss", bundle: .module), loss)) }
            if network.relayed { parts.append(String(localized: "relay", bundle: .module)) }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Shared Control Builders

    private func keyboardButton(title: LocalizedStringResource) -> some View {
        Button { keyboardRequests += 1 } label: {
            Label(title, systemImage: "keyboard").stageControl()
        }
    }

    private func typeTextButton(title: LocalizedStringResource) -> some View {
        Button { showsTextInput = true } label: {
            Label(title, systemImage: "textformat").stageControl()
        }
        .popover(isPresented: $showsTextInput) { textInputPopover }
    }

    @ViewBuilder
    private func refreshAction(stageStyled: Bool) -> some View {
        Button { session.refresh() } label: {
            if stageStyled {
                Label(.init("Refresh Screen", bundle: .module), systemImage: "arrow.clockwise").stageControl()
            } else {
                Label(.init("Refresh Screen", bundle: .module), systemImage: "arrow.clockwise")
            }
        }
    }

    @ViewBuilder
    private func connectAction(stageStyled: Bool) -> some View {
        if session.phase.isTerminal || session.phase == .idle {
            Button { session.connect() } label: {
                if stageStyled {
                    Label(.init("Connect", bundle: .module), systemImage: "play.circle").stageControl()
                } else {
                    Label(.init("Connect", bundle: .module), systemImage: "play.circle")
                }
            }
            .help(.init("Connect", bundle: .module))
        } else {
            Button { session.disconnect() } label: {
                if stageStyled {
                    Label(.init("Disconnect", bundle: .module), systemImage: "stop.circle").stageControl()
                } else {
                    Label(.init("Disconnect", bundle: .module), systemImage: "stop.circle")
                }
            }
            .help(.init("Disconnect", bundle: .module))
        }
    }

    @ViewBuilder private var displayChoices: some View {
        Section {
            ForEach(session.displays) { display in
                Button {
                    session.switchDisplay(display.id)
                } label: {
                    let title = display.name.isEmpty ? String(localized: "Display \(display.id)", bundle: .module) : display.name
                    if display.id == session.selectedDisplayID {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        }
        if session.displays.count > 1 {
            Button { session.nextDisplay() } label: {
                Label(.init("Next Display", bundle: .module), systemImage: "arrow.right.square")
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
        }
        if session.canAddDisplays {
            Section {
                Button {
                    session.addVirtualDisplay(width: Int(stagePixels.width), height: Int(stagePixels.height))
                } label: {
                    Label(.init("Add Virtual Display", bundle: .module), systemImage: "plus.rectangle.on.rectangle")
                }
                ForEach(session.displays.filter(\.isVirtual)) { display in
                    Button(role: .destructive) {
                        session.removeVirtualDisplay(display.id)
                    } label: {
                        Label(.init("Remove \(display.name)", bundle: .module), systemImage: "minus.rectangle")
                    }
                    .destructiveIcon()
                    .disabled(session.displays.count < 2)
                }
            }
        }
    }

    private func measure(_ size: CGSize) {
        let scale = max(displayScale, 1)
        let width = (Int(size.width * scale) / 2) * 2
        let height = (Int(size.height * scale) / 2) * 2
        guard width >= 640, height >= 480 else { return }
        stagePixels = CGSize(width: width, height: height)
    }

    private static let bitrateStyle = ByteCountFormatStyle(
        style: .decimal,
        allowedUnits: [.kb, .mb, .gb],
        spellsOutZero: false,
        includesActualByteCount: false
    )

    private static func rate(_ bits: Int) -> String {
        "\(bitrateStyle.format(Int64(max(bits, 0) / 8)))/s"
    }

    @ViewBuilder private var qualityChoices: some View {
        Section(.init("Frame Rate", bundle: .module)) {
            Picker(.init("Frame Rate", bundle: .module), selection: streamBinding(\.fps)) {
                ForEach(RemoteDesktopStreamSettings.frameRates, id: \.self) { fps in
                    Text("\(fps) fps", bundle: .module).tag(fps)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Section(.init("Quality", bundle: .module)) {
            Picker(.init("Quality", bundle: .module), selection: streamBinding(\.quality)) {
                ForEach(RemoteDesktopStreamSettings.qualities, id: \.value) { preset in
                    Text(preset.title).tag(preset.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle(.init("True Colour (4:4:4)", bundle: .module), isOn: streamBinding(\.trueColor))
        }
        if session.phase != .connected, session.phase != .authenticating {
            Section {
                Text("Applies when connected", bundle: .module)
            }
        }
    }

    private func streamBinding<Value>(_ field: WritableKeyPath<RemoteDesktopStreamSettings, Value>) -> Binding<Value> {
        Binding(
            get: { session.streamSettings[keyPath: field] },
            set: { value in
                var settings = session.streamSettings
                settings[keyPath: field] = value
                session.setStreamSettings(settings)
            }
        )
    }

    private var specialKeysMenu: some View {
        Menu {
            Button(.init("Esc", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.escape)) }
            Button(.init("Tab", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.tab)) }
            Button(.init("Return", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.return)) }
            Button(.init("Delete ⌦", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.deleteForward)) }
            Divider()
            Button(.init("Ctrl+Alt+Del", bundle: .module)) { send(RemoteDesktopSpecialKeys.ctrlAltDelete) }
            Button(.init("Alt+Tab", bundle: .module)) {
                send(RemoteDesktopSpecialKeys.combo(
                    [RemoteDesktopSpecialKeys.alt],
                    RemoteDesktopSpecialKeys.tab
                ))
            }
            Button(.init("Win / Super", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.super)) }
            Divider()
            Menu(.init("Function Keys", bundle: .module)) {
                ForEach(1 ... 12, id: \.self) { n in
                    Button(.init("F\(n)", bundle: .module)) {
                        send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.functionKey(n)))
                    }
                }
            }
            Menu(.init("Navigation", bundle: .module)) {
                Button(.init("Home", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.home)) }
                Button(.init("End", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.end)) }
                Button(.init("Page Up", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.pageUp)) }
                Button(.init("Page Down", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.pageDown)) }
                Button(.init("Insert", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.insert)) }
                Button(.init("Backspace", bundle: .module)) { send(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.backspace)) }
            }
        } label: {
            Label(.init("Keys", bundle: .module), systemImage: "command").stageControl()
        }
        .help(.init("Send a special key the local keyboard can not reach", bundle: .module))
    }

    private func send(_ strokes: [RemoteDesktopKeyStroke]) {
        session.sendKeys(strokes)
    }

    private var viewOnlyButton: some View {
        Button { session.viewOnly.toggle() } label: {
            Label(session.viewOnly ? LocalizedStringResource("View Only", bundle: .module) : LocalizedStringResource("Control", bundle: .module), systemImage: session.viewOnly ? "eye" : "cursorarrow.motionlines").stageControl()
                .foregroundStyle(session.viewOnly ? Color.rxAccent : Color.rxInk)
        }
        .help(session.viewOnly ? LocalizedStringResource("View only: input stays local. Click to take control", bundle: .module) : LocalizedStringResource("Watch without sending mouse or keys", bundle: .module))
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
        private var touchModeMenu: some View {
            Menu {
                Section {
                    ForEach(RemoteDesktopTouchMode.allCases, id: \.self) { mode in
                        Button {
                            touchMode = mode
                        } label: {
                            if mode == touchMode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                }
                Section {
                    switch touchMode {
                    case .trackpad:
                        Text("Drag to move the pointer, tap to click, hold then drag to drag", bundle: .module)
                    case .direct:
                        Text("Tap to click there, drag to drag, hold to right-click", bundle: .module)
                    }
                    Text("Two fingers: tap to right-click, drag to scroll, pinch to zoom", bundle: .module)
                    Text("Three fingers: tap for the keyboard", bundle: .module)
                }
            } label: {
                Label(touchMode.title, systemImage: touchMode.systemImage).stageControl()
            }
            .help(.init("How a finger moves the pointer", bundle: .module))
        }
    #endif

    private var clipboardMenu: some View {
        Menu {
            Button {
                session.syncLocalClipboardIfChanged()
                let text = RemoteDesktopClipboard.read() ?? ""
                guard !text.isEmpty else {
                    flash(String(localized: "Pasteboard is empty", bundle: .module))
                    return
                }
                session.pushClipboard(text)
                flash(String(localized: "Sent \(text.count) characters to the remote clipboard", bundle: .module))
            } label: {
                Label(.init("Push local clipboard", bundle: .module), systemImage: "doc.on.clipboard")
            }
            Button {
                session.syncLocalClipboardIfChanged()
                let text = session.remoteClipboard.isEmpty ? (RemoteDesktopClipboard.read() ?? "") : session.remoteClipboard
                guard !text.isEmpty else {
                    flash(String(localized: "Remote clipboard is empty", bundle: .module))
                    return
                }
                RemoteDesktopClipboard.write(text)
                flash(String(localized: "Copied \(text.count) characters from the remote clipboard", bundle: .module))
            } label: {
                Label(.init("Pull remote clipboard", bundle: .module), systemImage: "clipboard")
            }
        } label: {
            Label(.init("Clipboard", bundle: .module), systemImage: "clipboard").stageControl()
        }
        .help(.init("The clipboard syncs itself while connected; these push and pull by hand", bundle: .module))
    }

    @ViewBuilder private var officialAppChoices: some View {
        #if os(macOS)
            if UULocalBridge.cliInstalled || UULocalBridge.officialAppInstalled {
                Button(.init("Open in UU Remote app", bundle: .module)) {
                    flashError { try await UULocalBridge.openControlInOfficialApp(for: session.machine) }
                }
                if UULocalBridge.cliInstalled {
                    Button(.init("Open remote terminal (uuyc-cli)", bundle: .module)) {
                        flashError { try await UULocalBridge.openTerminalInOfficialApp(for: session.machine) }
                    }
                }
            } else {
                Text("UURemote.app is not installed", bundle: .module)
            }
        #else
            if officialAppInstalled {
                Button(.init("Open in UU Remote app (PiP)", bundle: .module)) {
                    UULocalBridge.openControlInOfficialApp(for: session.machine)
                }
                Button(.init("Re-authorize this device", bundle: .module)) {
                    UULocalBridge.openAuthorizeInOfficialApp(for: session.machine)
                }
            } else {
                Text("UURemote app is not installed", bundle: .module)
            }
        #endif
    }

    private var textInputPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type text on the remote host", bundle: .module)
                .font(.rxCaption)
                .foregroundStyle(Color.rxInkSecondary)
            HStack {
                TextField(String(localized: "Text to send", bundle: .module), text: $textDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 220)
                    .onSubmit { sendDraft() }
                Button(.init("Send", bundle: .module)) { sendDraft() }
                    .disabled(textDraft.isEmpty)
            }
        }
        .padding(12)
    }

    private func sendDraft() {
        guard !textDraft.isEmpty else { return }
        session.typeText(textDraft)
        textDraft = ""
        showsTextInput = false
    }

    #if os(macOS)
        /// Runs `action`, and says so when it fails.
        private func flashError(_ action: @escaping @MainActor () async throws -> Void) {
            Task {
                do { try await action() } catch { flash(error.localizedDescription, for: 4) }
            }
        }
    #endif

    private func flash(_ message: String, for seconds: Double = 2) {
        toastTask?.cancel()
        withAnimation { toast = message }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }
}

private extension Label {
    func stageControl() -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
            labelStyle(StageControlLabelStyle())
        #else
            labelStyle(.iconOnly)
        #endif
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
    private struct StageControlLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: 3) {
                configuration.icon
                    .font(.system(size: 18))
                    .frame(height: 22)
                configuration.title
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 52, minHeight: 44)
            .contentShape(Rectangle())
        }
    }
#endif
