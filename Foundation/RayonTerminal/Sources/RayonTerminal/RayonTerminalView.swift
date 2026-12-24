import GhosttyTerminal
import SwiftUI

#if os(macOS)
    import AppKit

    /// Ghostty's native terminal view on this platform.
    public typealias PlatformTerminalView = AppTerminalView
#else
    import UIKit

    public typealias PlatformTerminalView = UITerminalView
#endif

    /// One native terminal per SSH context. Copies of this SwiftUI value share the
/// same view/session, preserving scrollback when a terminal moves between windows.
public struct RayonTerminalView: Sendable {
    nonisolated let session: RayonTerminalSession
    #if os(macOS)
        private var didTakeOver: (@MainActor () -> Void)?
    #endif

    nonisolated public init() { session = RayonTerminalSession() }

    /// Shows `data`; false when so much waits to be shown that a source
    /// that can pause should `waitForRoom()` before the next.
    @discardableResult
    nonisolated public func write(_ data: Data) -> Bool {
        if !data.isEmpty { session.receive(data) }
        return !session.backlog.isFull
    }

    /// Returns once there is room for more output, or the task is cancelled.
    nonisolated public func waitForRoom() async {
        await session.backlog.waitForRoom()
    }

    nonisolated public func write(_ string: String) {
        guard !string.isEmpty else { return }
        session.receive(Data(string.utf8))
    }

    /// Puts `text` at the prompt as a paste, which a shell that knows pastes
    /// holds there. One that does not runs each line, and Ghostty does not
    /// say which it is: several lines are asked about first.
    /// - Parameter inserted: called once the text is there.
    @MainActor public func insert(_ text: String, inserted: @escaping () -> Void = {}) {
        let session = session
        let paste = {
            _ = session.platformView().paste(text: text)
            inserted()
        }
        guard text.contains(where: \.isNewline), TerminalSettings.shared.value("clipboard-paste-protection") != "false" else {
            return paste()
        }
        session.callbacks.receiveClipboard(TerminalClipboardQuestion(pasting: text) { if $0 { paste() } })
    }

    /// Shows the newest output, as typing does.
    @MainActor public func scrollToBottom() {
        _ = session.platformView().performBindingAction("scroll_to_bottom")
    }

    /// Searches the terminal's screen and scrollback with Ghostty's own
    /// search: every match is highlighted and the viewport moves to the
    /// selected one. An empty query ends the search.
    @MainActor public func search(_ query: String) {
        let needle = query.replacingOccurrences(of: "\n", with: " ")
        _ = session.platformView().performBindingAction(needle.isEmpty ? "end_search" : "search:\(needle)")
    }

    /// Selects the next match further down the output (or, `backwards`,
    /// further up) and scrolls it into view. Ghostty searches from the
    /// newest output back, so its `next` is the one above.
    @MainActor public func showNextMatch(backwards: Bool = false) {
        _ = session.platformView().performBindingAction("navigate_search:\(backwards ? "next" : "previous")")
    }

    @MainActor public func endSearch() {
        _ = session.platformView().performBindingAction("end_search")
    }

    nonisolated public func setTerminalFontSize(with size: Int, preferConfigured: Bool = false) {
        session.callbacks.setFontSize(size)
        let session = session
        DispatchQueue.main.async { session.applyFontSize(preferConfigured: preferConfigured) }
    }

    nonisolated public func requestTerminalSize() -> CGSize { session.callbacks.terminalSize }

    /// Copy on Select, for every terminal: a finished selection is copied to
    /// the system clipboard. The app stores the preference and sets it here.
    @MainActor public static func setCopyOnSelect(_ enabled: Bool) {
        RayonTerminalConfiguration.setCopyOnSelect(enabled)
    }

    /// Whether programs, for every terminal, may read and replace the system
    /// clipboard (OSC 52). The app stores the preferences and sets them here.
    @MainActor public static func setClipboardAccess(read: TerminalAccess, write: TerminalAccess) {
        RayonTerminalConfiguration.setClipboardAccess(read: read, write: write)
    }

    /// For a terminal kept mounted while another page is shown: a hidden
    /// terminal stops rendering and gives up keyboard focus (so typing never
    /// lands in a session you can't see); shown again, it takes focus back.
    @MainActor public func setActive(_ active: Bool, focus: Bool = true) {
        session.setActive(active, focus: focus)
    }

    #if os(iOS)
        /// Gives the terminal the keyboard without a tap, for who types on a
        /// hardware keyboard: without one this raises the one on screen.
        @MainActor public func takeKeyboard() { session.takeKeyboard() }

        @MainActor public var hasKeyboard: Bool { session.platformView().isFirstResponder }
    #endif

    @discardableResult
    nonisolated public func setupBufferChain(callback: (@MainActor (String) -> Void)?) -> Self {
        session.callbacks.setInput(callback)
        return self
    }

    @discardableResult
    nonisolated public func setupTitleChain(callback: (@MainActor (String) -> Void)?) -> Self {
        session.callbacks.setTitle(callback)
        return self
    }

    @discardableResult
    nonisolated public func setupBellChain(callback: (@MainActor () -> Void)?) -> Self {
        session.callbacks.setBell(callback)
        return self
    }

    @discardableResult
    nonisolated public func setupReportChain(callback: (@MainActor (TerminalReport) -> Void)?) -> Self {
        session.callbacks.setReport(callback)
        return self
    }

    /// Asks before a program uses the clipboard and before a paste that could
    /// run commands. Without a callback, both are refused.
    @discardableResult
    nonisolated public func setupClipboardChain(callback: (@MainActor (TerminalClipboardQuestion) -> Void)?) -> Self {
        session.callbacks.setClipboard(callback)
        return self
    }

    @discardableResult
    nonisolated public func setupSizeChain(callback: (@MainActor (CGSize) -> Void)?) -> Self {
        session.callbacks.setResize(callback)
        return self
    }
}

#if os(macOS)
    extension RayonTerminalView: NSViewRepresentable {
        public func makeNSView(context _: Context) -> TerminalHostView { TerminalHostView(terminal: session.platformView()) }
        public func updateNSView(_ view: TerminalHostView, context _: Context) { view.didTakeOver = didTakeOver }

        /// Runs `action` when the terminal comes here from another window.
        public func onTakeOver(_ action: @escaping @MainActor () -> Void) -> Self {
            var view = self
            view.didTakeOver = action
            return view
        }

        /// Whether a window on screen shows it.
        @MainActor public var isOnScreen: Bool { session.platformView().window?.isVisible == true }
    }
#else
    extension RayonTerminalView: UIViewRepresentable {
        public func makeUIView(context _: Context) -> TerminalHostView { TerminalHostView(terminal: session.platformView()) }
        public func updateUIView(_: TerminalHostView, context _: Context) {}
    }
#endif

/// Only the immutable/thread-safe transport objects cross queues. AppKit storage
/// and all Ghostty view operations are explicitly main-actor isolated.
final class RayonTerminalSession: Sendable {
    let callbacks: TerminalCallbacks
    /// Output that arrives before the view attaches is kept by Ghostty itself
    /// (up to 1 MiB) and replayed on attach.
    let backend: InMemoryTerminalSession
    let backlog: TerminalBacklog
    @MainActor private var presentation: TerminalPresentation?

    init() {
        let callbacks = TerminalCallbacks()
        self.callbacks = callbacks
        let backend = InMemoryTerminalSession(
            write: { callbacks.receiveInput($0) },
            resize: { callbacks.receiveSize(columns: Int($0.columns), rows: Int($0.rows)) }
        )
        self.backend = backend
        backlog = TerminalBacklog(backend: backend)
    }

    func receive(_ output: Data) {
        backend.receive(output)
        backlog.deliverReports()
    }

    @MainActor func platformView() -> PlatformTerminalView {
        ensurePresentation().view
    }

    @MainActor func takeKeyboard() { ensurePresentation().takeFocus() }

    @MainActor func applyFontSize(preferConfigured: Bool) { presentation?.applyFontSize(preferConfigured: preferConfigured) }

    @MainActor func setActive(_ active: Bool, focus: Bool = true) {
        let presentation = ensurePresentation()
        presentation.setDesiredFocus(active && focus)
        let view = presentation.view
        view.setSurfaceVisible(active)
        #if os(macOS)
            if active, focus {
                presentation.takeFocus()
            } else {
                if view.window?.firstResponder === view {
                    view.window?.makeFirstResponder(nil)
                }
                _ = view.resignFirstResponder()
            }
        #elseif targetEnvironment(macCatalyst)
            if active, focus {
                DispatchQueue.main.async { view.becomeFirstResponder() }
            } else {
                _ = view.resignFirstResponder()
            }
        #else
            // Taking focus automatically would raise the software keyboard;
            // resigning unfocused panes still switches their cursor to hollow.
            if !active || !focus {
                _ = view.resignFirstResponder()
            }
        #endif
    }

    @MainActor private func ensurePresentation() -> TerminalPresentation {
        if let presentation { return presentation }
        let created = TerminalPresentation(session: self)
        presentation = created
        return created
    }
}

@MainActor
private final class TerminalPresentation: NSObject, TerminalSurfaceTitleDelegate,
    TerminalSurfaceBellDelegate, TerminalSurfaceLifecycleDelegate,
    TerminalSurfaceClipboardConfirmationDelegate, TerminalSurfaceProgressReportDelegate,
    TerminalSurfaceCommandFinishedDelegate, TerminalSurfaceDesktopNotificationDelegate,
    TerminalSurfaceOpenURLDelegate
{
    let view: PlatformTerminalView
    private let callbacks: TerminalCallbacks
    private let backlog: TerminalBacklog
    private var initialFontPreferenceApplied = false
    private var hasExplicitSessionFontSize = false
    private var lastAppliedFontSize: Double?
    private var didAttach = false
    private var desiredFocus = false

    // SSH workers may release the last session reference. Ghostty's coordinator
    // requires main-actor teardown, including destruction of this view's fields.
    isolated deinit { NotificationCenter.default.removeObserver(self) }

    init(session: RayonTerminalSession) {
        callbacks = session.callbacks
        backlog = session.backlog
        #if os(macOS)
            let view = WindowAwareTerminalView(frame: .zero)
        #else
            let view = TouchSelectionTerminalView(frame: .zero)
        #endif
        view.backlog = backlog
        self.view = view
        super.init()
        #if os(macOS)
            view.didJoinWindow = { [weak self] in self?.takeFocus(onlyIfFree: true) }
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(configurationDidApply), name: RayonTerminalConfiguration.didApply, object: nil)
        view.delegate = self
        view.controller = RayonTerminalConfiguration.controller
        // Never use the default .exec backend: SSH remains owned by Rayon.
        view.configuration = TerminalSurfaceOptions(
            backend: .inMemory(session.backend), fontSize: Float(Self.surfaceFontSize(RayonTerminalConfiguration.appliedFontSize ?? Double(callbacks.fontSize)))
        )
    }

    func applyFontSize(preferConfigured: Bool) {
        if preferConfigured && initialFontPreferenceApplied { return }
        initialFontPreferenceApplied = true
        if preferConfigured {
            applyConfiguredFontSize()
            return
        }
        hasExplicitSessionFontSize = true
        setSurfaceFontSize(Double(callbacks.fontSize))
    }

    /// The size to give the surface for a font size in points. Ghostty's UIKit
    /// surface converts points at 96 dpi, as on iOS; on the Mac, Catalyst
    /// included, a point is 1/72 inch, as the AppKit surface takes it.
    static func surfaceFontSize(_ points: Double) -> Double {
        #if targetEnvironment(macCatalyst)
            points * 72 / 96
        #else
            points
        #endif
    }

    @objc private func configurationDidApply() {
        initialFontPreferenceApplied = true
        hasExplicitSessionFontSize = false
        applyConfiguredFontSize()
    }

    private func applyConfiguredFontSize() {
        let size = hasExplicitSessionFontSize
            ? Double(callbacks.fontSize)
            : (RayonTerminalConfiguration.appliedFontSize ?? Double(callbacks.fontSize))
        setSurfaceFontSize(size)
    }

    private func setSurfaceFontSize(_ points: Double) {
        let effective = Self.surfaceFontSize(points)
        guard effective != lastAppliedFontSize else { return }
        // Changing configuration.fontSize would recreate the surface and erase
        // scrollback. A binding action updates the existing surface in place.
        if view.performBindingAction("set_font_size:\(effective)") {
            lastAppliedFontSize = effective
        }
    }

    func setDesiredFocus(_ focused: Bool) {
        desiredFocus = focused
    }

    /// On the next turn of the run loop, once the view is where the update
    /// puts it, unless the terminal has lost its turn by then.
    func takeFocus(onlyIfFree: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            guard let self, desiredFocus else { return }
            #if os(macOS)
                if onlyIfFree, view.window?.firstResponder !== view.window { return }
            #endif
            view.acquireProgrammaticFocus()
        }
    }

    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        backlog.setHasSurface(true)
        if !didAttach {
            lastAppliedFontSize = nil
            applyConfiguredFontSize()
            didAttach = true
        }
        // Ghostty creates surfaces with `focused = true`; synchronize with
        // the pane's actual focus state so unfocused split panes render
        // hollow cursors immediately on attach.
        if desiredFocus {
            #if os(macOS)
                takeFocus()
            #endif
        } else {
            _ = view.resignFirstResponder()
        }
    }

    func terminalDidDetachSurface() { backlog.setHasSurface(false) }
    func terminalDidChangeTitle(_ title: String) { callbacks.receiveTitle(title) }
    func terminalDidRingBell() { callbacks.receiveBell() }

    func terminalDidReportProgress(state: TerminalProgressState, percent: Int?) {
        callbacks.receiveReport(.progress(TerminalProgress(state, percent: percent)))
    }

    func terminalDidFinishCommand(exitCode: Int?, durationNanos: UInt64) {
        callbacks.receiveReport(.commandFinished(exitCode: exitCode, duration: .nanoseconds(durationNanos)))
    }

    func terminalDidRequestDesktopNotification(title: String, body: String) {
        callbacks.receiveReport(.message([title, body].filter { !$0.isEmpty }.joined(separator: ": ")))
    }

    func terminalDidRequestOpenURL(_ url: String, kind _: TerminalOpenURLKind) {
        callbacks.receiveReport(.link(url))
    }

    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        callbacks.receiveClipboard(TerminalClipboardQuestion(request))
    }
}

#if os(macOS)
    private final class WindowAwareTerminalView: AppTerminalView {
        var backlog: TerminalBacklog?
        /// Going between a split and the page, the view leaves the window
        /// for a moment, and the keyboard with it.
        var didJoinWindow: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            backlog?.setInWindow(window != nil)
            if window != nil { didJoinWindow?() }
        }
    }
#else
    /// A touch selection is drawn and read by the view itself, never through
    /// Ghostty's selection, so neither Ghostty's copy binding nor its
    /// `copy-on-select` sees it. Its menu is where both are settled: the menu
    /// opens when a selection is made and again when a handle is let go.
    private final class TouchSelectionTerminalView: UITerminalView {
        var backlog: TerminalBacklog?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            backlog?.setInWindow(window != nil)
        }

        override func touchSelectionMenuItems(for context: TerminalTouchSelectionMenuContext) -> [UIMenuElement] {
            let text = context.selectedText
            if RayonTerminalConfiguration.copyOnSelect, !text.isEmpty {
                UIPasteboard.general.string = text
            }
            return super.touchSelectionMenuItems(for: context).map { element in
                guard let copy = element as? UIAction, copy.identifier.rawValue == "terminal.copy" else { return element }
                // The stock Copy reads the cells again and copies nothing when
                // they no longer read back exactly as selected (output arrived,
                // the viewport moved). Fall back to the text the menu was built for.
                return UIAction(title: copy.title, image: copy.image, identifier: copy.identifier) { [weak self] _ in
                    if self?.copySelectedTextToPasteboard() != true, !text.isEmpty {
                        UIPasteboard.general.string = text
                    }
                }
            }
        }
    }
#endif
