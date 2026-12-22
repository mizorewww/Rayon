//
//  RemoteDesktopCanvas.swift
//  RayonModule
//
//  The interactive remote-desktop canvas shared by both apps. Draws the
//  session's frames aspect-fit, overlays the remote cursor when the host
//  draws its own pointer, and turns pointer, wheel and keyboard events
//  into `RemoteDesktopSession` input calls.
//

import RoyalVNCKit
import SwiftUI

/// Shared aspect-fit, cursor scaling, normalized coordinate mapping, and
/// scroll-wheel tick accumulation across UIKit and AppKit canvases.
enum RemoteDesktopCanvasGeometry {
    static let scrollTickPoints: CGFloat = 28

    static func aspectFitRect(framebuffer: CGSize, in bounds: CGRect) -> CGRect {
        guard framebuffer.width > 0, framebuffer.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / framebuffer.width, bounds.height / framebuffer.height)
        let size = CGSize(width: framebuffer.width * scale, height: framebuffer.height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func cursorFrame(position: CGPoint, pixelSize: CGSize, framebuffer: CGSize, in displayRect: CGRect) -> CGRect {
        let w = framebuffer.width > 0 ? pixelSize.width * displayRect.width / framebuffer.width : pixelSize.width
        let h = framebuffer.height > 0 ? pixelSize.height * displayRect.height / framebuffer.height : pixelSize.height
        return CGRect(
            x: displayRect.minX + position.x * displayRect.width,
            y: displayRect.minY + position.y * displayRect.height,
            width: w,
            height: h
        )
    }

    /// Maps a view point to normalized framebuffer coordinates (`0...1`),
    /// allowing a 5% letterbox slop at the edges.
    static func normalizedPoint(location: CGPoint, in displayRect: CGRect, framebuffer: CGSize) -> CGPoint? {
        guard displayRect.width > 0, displayRect.height > 0, framebuffer.width > 0 else { return nil }
        let nx = (location.x - displayRect.minX) / displayRect.width
        let ny = (location.y - displayRect.minY) / displayRect.height
        guard nx >= -0.05, nx <= 1.05, ny >= -0.05, ny <= 1.05 else { return nil }
        return CGPoint(x: min(max(nx, 0), 1), y: min(max(ny, 0), 1))
    }

    struct ScrollAccumulator {
        private var x: CGFloat = 0
        private var y: CGFloat = 0

        mutating func reset() {
            x = 0
            y = 0
        }

        mutating func accumulate(dx: CGFloat, dy: CGFloat) -> (dx: Double, dy: Double)? {
            x += dx
            y += dy
            let tick = RemoteDesktopCanvasGeometry.scrollTickPoints
            var ticksX: Double = 0
            var ticksY: Double = 0
            while x >= tick { ticksX += 1; x -= tick }
            while x <= -tick { ticksX -= 1; x += tick }
            while y >= tick { ticksY += 1; y -= tick }
            while y <= -tick { ticksY -= 1; y += tick }
            return (ticksX != 0 || ticksY != 0) ? (ticksX, ticksY) : nil
        }
    }
}

#if canImport(UIKit)
import UIKit

/// SwiftUI shell around `RemoteDesktopCanvasView`; the control chrome
/// lives in `RemoteDesktopStageView` above it.
public struct RemoteDesktopCanvas: UIViewRepresentable {
    @ObservedObject public var session: RemoteDesktopSession
    /// Bumped to toggle the software keyboard on platforms that have one.
    public var keyboardRequests: Int
    /// How fingers drive the pointer on a touch screen.
    public var touchMode: RemoteDesktopTouchMode

    public init(session: RemoteDesktopSession, keyboardRequests: Int = 0, touchMode: RemoteDesktopTouchMode = .trackpad) {
        self.session = session
        self.keyboardRequests = keyboardRequests
        self.touchMode = touchMode
    }

    public func makeUIView(context _: Context) -> RemoteDesktopCanvasView {
        let view = RemoteDesktopCanvasView()
        view.session = session
        view.touchMode = touchMode
        view.syncKeyboardRequests(keyboardRequests)
        view.follow(session)
        return view
    }

    public static func dismantleUIView(_ view: RemoteDesktopCanvasView, coordinator _: ()) {
        view.session?.stopObservingFrames(by: view)
    }

    public func updateUIView(_ view: RemoteDesktopCanvasView, context _: Context) {
        view.touchMode = touchMode
        if view.session !== session { view.follow(session) }
        view.applyKeyboardRequest(keyboardRequests)
    }
}

/// Draws the remote framebuffer and captures local input on iOS / iPadOS.
public final class RemoteDesktopCanvasView: UIView {
    public var session: RemoteDesktopSession?
    public var touchMode: RemoteDesktopTouchMode = .trackpad {
        didSet {
            guard touchMode != oldValue else { return }
            perform(gestures.cancelled())
            gestures.mode = touchMode
        }
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
        static let usesTouchGestures = true
    #else
        static let usesTouchGestures = false
    #endif

    private let frameView = RemoteDesktopFrameView()
    private let cursorView = UIImageView()
    private let localPointerView = UIImageView(image: RemoteDesktopCanvasView.arrow)
    private var framebufferSize: CGSize = .zero
    private var lastCursorCGImage: CGImage?
    private var cursorPosition = CGPoint.zero
    private var cursorPixelSize = CGSize.zero
    private var appliedKeyboardRequests = 0
    private var scrollAccumulator = RemoteDesktopCanvasGeometry.ScrollAccumulator()
    private var lastNormalized = CGPoint(x: 0.5, y: 0.5) {
        didSet { if Self.usesTouchGestures, lastNormalized != oldValue { setNeedsLayout() } }
    }
    private var primaryPress: UILongPressGestureRecognizer!
    private var secondaryPress: UITapGestureRecognizer!
    private var tertiaryPress: UITapGestureRecognizer!
    private var gestures = RemoteDesktopTouchGestures()
    private var viewport = RemoteDesktopViewport()
    private let keyboardProxy = RemoteDesktopKeyboardProxy()
    private var keyRepeat: (press: UIPress, task: Task<Void, Never>)?
    private var heldUsages: Set<Int> = []
    private var keysFromPresses: Set<Int> = []
    private var keysFromCommands: Set<Int> = []
    private var pressesFromCommands: Set<UIPress> = []
    #if os(iOS) && !targetEnvironment(macCatalyst)
        private var pointerInteraction: UIPointerInteraction?
        private let dragFeedback = UIImpactFeedbackGenerator(style: .light)
    #endif

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func commonInit() {
        backgroundColor = .black
        isUserInteractionEnabled = true
        isMultipleTouchEnabled = Self.usesTouchGestures
        cursorView.isUserInteractionEnabled = false
        cursorView.isHidden = true
        localPointerView.isUserInteractionEnabled = false
        localPointerView.isHidden = true
        addSubview(frameView)
        addSubview(cursorView)
        addSubview(localPointerView)
        keyboardProxy.canvas = self
        keyboardProxy.inputAccessoryView = keyboardAccessory
        keyboardProxy.isUserInteractionEnabled = false
        addSubview(keyboardProxy)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hoverMoved(_:)))
        addGestureRecognizer(hover)

        primaryPress = UILongPressGestureRecognizer(target: self, action: #selector(pressRecognized(_:)))
        primaryPress.minimumPressDuration = 0
        primaryPress.allowableMovement = .greatestFiniteMagnitude
        if Self.usesTouchGestures {
            primaryPress.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.indirectPointer.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue),
            ]
        }
        addGestureRecognizer(primaryPress)

        secondaryPress = UITapGestureRecognizer(target: self, action: #selector(clickRecognized(_:)))
        secondaryPress.buttonMaskRequired = .secondary
        addGestureRecognizer(secondaryPress)

        tertiaryPress = UITapGestureRecognizer(target: self, action: #selector(clickRecognized(_:)))
        tertiaryPress.buttonMaskRequired = .button(3)
        addGestureRecognizer(tertiaryPress)

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrollPanned(_:)))
        scroll.allowedScrollTypesMask = [.discrete, .continuous]
        scroll.minimumNumberOfTouches = 0
        scroll.maximumNumberOfTouches = 0
        addGestureRecognizer(scroll)

        #if os(iOS) && !targetEnvironment(macCatalyst)
            let pointer = UIPointerInteraction(delegate: self)
            addInteraction(pointer)
            pointerInteraction = pointer
        #endif
    }

    // MARK: - Frames

    func follow(_ session: RemoteDesktopSession) {
        if let previous = self.session, previous !== session { previous.stopObservingFrames(by: self) }
        self.session = session
        session.observeFrames(
            by: self,
            frame: { [weak self] picture, size in self?.applyFrame(picture, framebufferSize: size) },
            cursor: { [weak self] cursor in self?.applyCursor(cursor) }
        )
        applyFrame(session.framePicture, framebufferSize: session.framebufferSize)
        applyCursor(session.remoteCursor)
    }

    func applyFrame(_ picture: RemoteDesktopPicture?, framebufferSize: CGSize) {
        let first = frameView.picture == nil
        if let picture { frameView.show(picture) }
        guard framebufferSize != self.framebufferSize || frameView.frame.isEmpty || (first && picture != nil) else { return }
        self.framebufferSize = framebufferSize
        setNeedsLayout()
    }

    func applyCursor(_ cursor: RemoteCursorInfo?) {
        let wasHidden = cursorView.isHidden
        if let cursor, cursor.visible, let image = cursor.image {
            if image !== lastCursorCGImage {
                lastCursorCGImage = image
                cursorView.image = UIImage(cgImage: image)
            }
            cursorView.isHidden = false
            cursorPosition = CGPoint(x: cursor.x, y: cursor.y)
            cursorPixelSize = CGSize(width: max(CGFloat(cursor.width), 1), height: max(CGFloat(cursor.height), 1))
        } else {
            lastCursorCGImage = nil
            cursorView.image = nil
            cursorView.isHidden = true
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
            if wasHidden != cursorView.isHidden { pointerInteraction?.invalidate() }
        #endif
        setNeedsLayout()
    }

    /// Vector SF Symbol pointer image with contrast shadow for touch trackpad mode.
    static let arrow: UIImage = {
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        guard let symbol = UIImage(systemName: "cursorarrow", withConfiguration: config) else {
            return UIImage()
        }
        let pad: CGFloat = 2
        let size = CGSize(width: symbol.size.width + pad * 2, height: symbol.size.height + pad * 2)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.setShadow(
                offset: CGSize(width: 0, height: 1),
                blur: 2,
                color: UIColor.black.withAlphaComponent(0.65).cgColor
            )
            symbol.withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(at: CGPoint(x: pad, y: pad))
        }
    }()

    private static let arrowTip = CGPoint(x: 4, y: 3)

    private var drawsPointer: Bool {
        !cursorView.isHidden || !localPointerView.isHidden
    }

    var imageRect: CGRect {
        RemoteDesktopCanvasGeometry.aspectFitRect(framebuffer: framebufferSize, in: bounds)
    }

    var displayRect: CGRect {
        viewport.rect(fitting: imageRect, in: bounds)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let rect = displayRect
        frameView.frame = rect
        let showsLocal = Self.usesTouchGestures && cursorView.isHidden && framebufferSize.width > 0 && frameView.picture != nil
        if localPointerView.isHidden == showsLocal {
            localPointerView.isHidden = !showsLocal
            #if os(iOS) && !targetEnvironment(macCatalyst)
                pointerInteraction?.invalidate()
            #endif
        }
        if showsLocal {
            let size = localPointerView.image?.size ?? .zero
            localPointerView.frame = CGRect(
                x: rect.minX + lastNormalized.x * rect.width - Self.arrowTip.x,
                y: rect.minY + lastNormalized.y * rect.height - Self.arrowTip.y,
                width: size.width,
                height: size.height
            )
        }
        if !cursorView.isHidden {
            cursorView.frame = RemoteDesktopCanvasGeometry.cursorFrame(
                position: cursorPosition,
                pixelSize: cursorPixelSize,
                framebuffer: framebufferSize,
                in: rect
            )
        }
    }

    // MARK: - Pointer input

    private func normalizedPoint(_ location: CGPoint) -> CGPoint? {
        RemoteDesktopCanvasGeometry.normalizedPoint(location: location, in: displayRect, framebuffer: framebufferSize)
    }

    @objc private func hoverMoved(_ recognizer: UIHoverGestureRecognizer) {
        guard let point = normalizedPoint(recognizer.location(in: self)) else { return }
        switch recognizer.state {
        case .began, .changed:
            lastNormalized = point
            session?.pointerMoved(normalizedX: point.x, normalizedY: point.y)
        default:
            break
        }
    }

    @objc private func pressRecognized(_ recognizer: UILongPressGestureRecognizer) {
        let point = normalizedPoint(recognizer.location(in: self)) ?? lastNormalized
        switch recognizer.state {
        case .began:
            takeKeyFocus()
            lastNormalized = point
            session?.pointerButton(.left, isDown: true, normalizedX: point.x, normalizedY: point.y)
        case .changed:
            lastNormalized = point
            session?.pointerMoved(normalizedX: point.x, normalizedY: point.y)
        case .ended, .cancelled:
            session?.pointerButton(.left, isDown: false, normalizedX: point.x, normalizedY: point.y)
        default:
            break
        }
    }

    @objc private func clickRecognized(_ recognizer: UITapGestureRecognizer) {
        let button: MouseButton = recognizer === tertiaryPress ? .middle : .right
        guard let point = normalizedPoint(recognizer.location(in: self)) else { return }
        session?.pointerButton(button, isDown: true, normalizedX: point.x, normalizedY: point.y)
        session?.pointerButton(button, isDown: false, normalizedX: point.x, normalizedY: point.y)
    }

    @objc private func scrollPanned(_ recognizer: UIPanGestureRecognizer) {
        guard let point = normalizedPoint(recognizer.location(in: self)) else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        if recognizer.state == .began {
            scrollAccumulator.reset()
        }
        scroll(by: CGVector(dx: translation.x, dy: translation.y), at: point)
    }

    private func scroll(by delta: CGVector, at point: CGPoint) {
        guard let ticks = scrollAccumulator.accumulate(dx: delta.dx, dy: delta.dy) else { return }
        session?.scrolled(deltaX: ticks.dx, deltaY: ticks.dy, normalizedX: point.x, normalizedY: point.y)
    }

    // MARK: - Touch input

    private func fingers(_ touches: Set<UITouch>) -> [Int: CGPoint] {
        guard Self.usesTouchGestures else { return [:] }
        var fingers: [Int: CGPoint] = [:]
        for touch in touches where touch.type == .direct {
            fingers[ObjectIdentifier(touch).hashValue] = touch.location(in: self)
        }
        return fingers
    }

    private func now(_ event: UIEvent?) -> TimeInterval {
        event?.timestamp ?? ProcessInfo.processInfo.systemUptime
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = fingers(touches)
        guard !fingers.isEmpty else { return super.touchesBegan(touches, with: event) }
        takeKeyFocus()
        perform(gestures.began(fingers, at: now(event)))
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = fingers(touches)
        guard !fingers.isEmpty else { return super.touchesMoved(touches, with: event) }
        perform(gestures.moved(fingers, at: now(event)))
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = fingers(touches)
        guard !fingers.isEmpty else { return super.touchesEnded(touches, with: event) }
        perform(gestures.ended(Array(fingers.keys), at: now(event)))
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = fingers(touches)
        guard !fingers.isEmpty else { return super.touchesCancelled(touches, with: event) }
        perform(gestures.cancelled())
    }

    private func perform(_ actions: [RemoteDesktopTouchAction]) {
        for action in actions {
            switch action {
            case let .movePointer(by: delta):
                let rect = displayRect
                guard rect.width > 0, rect.height > 0, framebufferSize.width > 0 else { continue }
                lastNormalized = CGPoint(
                    x: min(max(lastNormalized.x + delta.dx / rect.width, 0), 1),
                    y: min(max(lastNormalized.y + delta.dy / rect.height, 0), 1)
                )
                session?.pointerMoved(normalizedX: lastNormalized.x, normalizedY: lastNormalized.y)
                if viewport.zoom > 1 {
                    viewport.reveal(lastNormalized, margin: 48, base: imageRect, bounds: bounds)
                    setNeedsLayout()
                }
            case let .placePointer(at: location):
                let rect = displayRect
                guard rect.width > 0, rect.height > 0, framebufferSize.width > 0 else { continue }
                lastNormalized = CGPoint(
                    x: min(max((location.x - rect.minX) / rect.width, 0), 1),
                    y: min(max((location.y - rect.minY) / rect.height, 0), 1)
                )
                session?.pointerMoved(normalizedX: lastNormalized.x, normalizedY: lastNormalized.y)
            case let .button(button, isDown):
                #if os(iOS) && !targetEnvironment(macCatalyst)
                    if isDown { dragFeedback.impactOccurred() }
                #endif
                session?.pointerButton(button, isDown: isDown, normalizedX: lastNormalized.x, normalizedY: lastNormalized.y)
            case let .click(button):
                session?.pointerButton(button, isDown: true, normalizedX: lastNormalized.x, normalizedY: lastNormalized.y)
                session?.pointerButton(button, isDown: false, normalizedX: lastNormalized.x, normalizedY: lastNormalized.y)
            case let .scroll(by: delta):
                scroll(by: delta, at: lastNormalized)
            case let .zoom(scale, anchor, pan):
                viewport.zoom(by: scale, anchor: anchor, pan: pan, base: imageRect, bounds: bounds)
                setNeedsLayout()
            case .toggleKeyboard:
                toggleKeyboard()
            }
        }
    }

    // MARK: - Keyboard input

    public override var canBecomeFirstResponder: Bool { true }

    #if os(iOS) && !targetEnvironment(macCatalyst)
        public override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return stopKeyRepeat() }
            DispatchQueue.main.async { [weak self] in self?.takeKeyFocus() }
        }
    #endif

    private func takeKeyFocus() {
        guard !isFirstResponder, !keyboardProxy.isFirstResponder else { return }
        _ = becomeFirstResponder()
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = keyboardProxy.isFirstResponder ? presses : presses.filter { !hardwareKey($0, isDown: true) }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = keyboardProxy.isFirstResponder ? presses : presses.filter { !hardwareKey($0, isDown: false) }
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = keyboardProxy.isFirstResponder ? presses : presses.filter { !hardwareKey($0, isDown: false) }
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    func hardwareKey(_ press: UIPress, isDown: Bool) -> Bool {
        guard let key = press.key else { return false }
        let usage = Int(key.keyCode.rawValue)
        let isModifier = usage == 0x39 || (0xE0 ... 0xE7).contains(usage)
        if isDown, keysFromCommands.contains(usage) {
            pressesFromCommands.insert(press)
            return true
        }
        if !isDown, pressesFromCommands.remove(press) != nil { return true }
        if isDown {
            heldUsages.insert(usage)
            keysFromPresses.insert(usage)
            DispatchQueue.main.async { [weak self] in self?.keysFromPresses.remove(usage) }
        } else {
            heldUsages.remove(usage)
        }
        if isDown, !isModifier { stopKeyRepeat() }
        if !isDown, press === keyRepeat?.press { stopKeyRepeat() }
        guard let stroke = RemoteDesktopKeymap.stroke(hidUsage: usage, typing: Self.keySymText(key), isDown: isDown) else {
            if isDown, RemoteDesktopKeymap.keySym(forCharacter: key.characters) != nil {
                session?.typeText(key.characters)
            }
            return true
        }
        session?.sendKeys([stroke])
        if isDown, !isModifier, !key.modifierFlags.contains(.command) { startKeyRepeat(press, stroke) }
        if !isDown, !isModifier { releaseArmedModifiers() }
        return true
    }

    public override var keyCommands: [UIKeyCommand]? {
        if keyboardProxy.markedTextRange != nil { return nil }
        let typing = keyboardProxy.isFirstResponder
        let modifiers: [UIKeyModifierFlags] = [[], .shift, .control, .alternate, .command, [.control, .alternate], [.control, .shift]]
        return Self.systemKeys.filter { !typing || !$0.typed }.flatMap { key in
            modifiers.map { flags in
                let command = UIKeyCommand(input: key.input, modifierFlags: flags, action: #selector(systemKeyCommand(_:)))
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
    }

    private static let systemKeys: [(input: String, usage: Int, typed: Bool)] = [
        (UIKeyCommand.inputEscape, 0x29, false),
        ("\t", 0x2B, false),
        ("\u{8}", 0x2A, true),
        ("\r", 0x28, true),
        (UIKeyCommand.inputHome, 0x4A, false),
        (UIKeyCommand.inputEnd, 0x4D, false),
        (UIKeyCommand.inputPageUp, 0x4B, false),
        (UIKeyCommand.inputPageDown, 0x4E, false),
        (UIKeyCommand.inputDelete, 0x4C, false),
        (UIKeyCommand.inputUpArrow, 0x52, false),
        (UIKeyCommand.inputDownArrow, 0x51, false),
        (UIKeyCommand.inputLeftArrow, 0x50, false),
        (UIKeyCommand.inputRightArrow, 0x4F, false),
    ]

    @objc private func systemKeyCommand(_ command: UIKeyCommand) {
        guard let usage = Self.systemKeys.first(where: { $0.input == command.input })?.usage,
              !heldUsages.contains(usage), !keysFromPresses.contains(usage),
              let stroke = RemoteDesktopKeymap.stroke(hidUsage: usage, typing: "", isDown: true)
        else { return }
        keysFromCommands.insert(usage)
        DispatchQueue.main.async { [weak self] in self?.keysFromCommands.remove(usage) }
        sendKey(stroke)
    }

    private static func keySymText(_ key: UIKey) -> String {
        guard key.modifierFlags.isDisjoint(with: [.control, .alternate, .command]) else {
            let text = key.charactersIgnoringModifiers
            return key.modifierFlags.contains(.shift) && text.count == 1 ? text.uppercased() : text
        }
        return key.characters
    }

    private func startKeyRepeat(_ press: UIPress, _ stroke: RemoteDesktopKeyStroke) {
        let task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
                while let session = self?.session {
                    session.sendKeys([stroke])
                    try await Task.sleep(for: .milliseconds(50))
                }
            } catch {}
        }
        keyRepeat = (press, task)
    }

    private func stopKeyRepeat() {
        keyRepeat?.task.cancel()
        keyRepeat = nil
    }

    // MARK: - Software keyboard

    func applyKeyboardRequest(_ requests: Int) {
        guard requests != appliedKeyboardRequests else { return }
        appliedKeyboardRequests = requests
        toggleKeyboard()
    }

    func syncKeyboardRequests(_ requests: Int) {
        appliedKeyboardRequests = requests
    }

    func toggleKeyboard() {
        if keyboardProxy.isFirstResponder {
            hideKeyboard()
        } else {
            _ = keyboardProxy.becomeFirstResponder()
        }
    }

    func hideKeyboard() {
        releaseModifiers()
        _ = keyboardProxy.resignFirstResponder()
        _ = becomeFirstResponder()
    }

    lazy var keyboardAccessory = RemoteDesktopKeyboardBar(canvas: self)

    // MARK: - Sticky modifiers

    private var stickyModifiers = RemoteDesktopStickyModifiers()

    var hasStickyModifiers: Bool { !stickyModifiers.active.isEmpty }

    func modifierActivation(_ modifier: RemoteDesktopStickyModifiers.Modifier) -> RemoteDesktopStickyModifiers.Activation {
        stickyModifiers[modifier]
    }

    func tapModifier(_ modifier: RemoteDesktopStickyModifiers.Modifier) {
        let wasDown = stickyModifiers[modifier] != .inactive
        let isDown = stickyModifiers.tap(modifier, at: CACurrentMediaTime()) != .inactive
        if isDown != wasDown { session?.sendKeys([modifier.stroke.with(isDown: isDown)]) }
        keyboardAccessory.refresh()
    }

    private func releaseArmedModifiers() {
        let released = stickyModifiers.consume()
        guard !released.isEmpty else { return }
        session?.sendKeys(released.reversed().map { $0.stroke.with(isDown: false) })
        keyboardAccessory.refresh()
    }

    func releaseModifiers() {
        let released = stickyModifiers.reset()
        guard !released.isEmpty else { return }
        session?.sendKeys(released.reversed().map { $0.stroke.with(isDown: false) })
        keyboardAccessory.refresh()
    }

    func sendKey(_ key: RemoteDesktopKeyStroke) {
        sendKeys(RemoteDesktopSpecialKeys.click(key))
    }

    func sendKeys(_ strokes: [RemoteDesktopKeyStroke]) {
        session?.sendKeys(strokes)
        releaseArmedModifiers()
    }

    // MARK: - Typed text

    func insertTyped(_ text: String) {
        guard hasStickyModifiers || text == "\n" || text == "\r" else {
            session?.typeText(text)
            return
        }
        let shifted = stickyModifiers[.shift] != .inactive
        var strokes: [RemoteDesktopKeyStroke] = []
        for character in shifted ? text.uppercased() : text {
            guard let (key, shift) = RemoteDesktopKeymap.key(typing: character) else {
                session?.sendKeys(strokes)
                strokes = []
                session?.typeText(String(character))
                continue
            }
            let needsShift = shift && !shifted
            strokes += needsShift ? RemoteDesktopSpecialKeys.combo([RemoteDesktopSpecialKeys.shift], key) : RemoteDesktopSpecialKeys.click(key)
        }
        sendKeys(strokes)
    }

    func deleteTypedBackward() {
        sendKey(RemoteDesktopSpecialKeys.backspace)
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
    extension RemoteDesktopCanvasView: UIPointerInteractionDelegate {
        public func pointerInteraction(_: UIPointerInteraction, styleFor _: UIPointerRegion) -> UIPointerStyle? {
            guard drawsPointer else { return nil }
            if !cursorView.isHidden, !bounds.intersects(cursorView.frame) { return nil }
            return .hidden()
        }
    }
#endif

#elseif canImport(AppKit)
import AppKit

/// SwiftUI shell around `RemoteDesktopCanvasNSView` on native macOS.
public struct RemoteDesktopCanvas: NSViewRepresentable {
    @ObservedObject public var session: RemoteDesktopSession
    public var keyboardRequests: Int
    public var touchMode: RemoteDesktopTouchMode

    public init(session: RemoteDesktopSession, keyboardRequests: Int = 0, touchMode: RemoteDesktopTouchMode = .trackpad) {
        self.session = session
        self.keyboardRequests = keyboardRequests
        self.touchMode = touchMode
    }

    public func makeNSView(context _: Context) -> RemoteDesktopCanvasNSView {
        let view = RemoteDesktopCanvasNSView()
        view.follow(session)
        return view
    }

    public static func dismantleNSView(_ view: RemoteDesktopCanvasNSView, coordinator _: ()) {
        view.session?.stopObservingFrames(by: view)
    }

    public func updateNSView(_ view: RemoteDesktopCanvasNSView, context _: Context) {
        if view.session !== session { view.follow(session) }
    }
}

/// AppKit backend for the remote-desktop canvas.
public final class RemoteDesktopCanvasNSView: NSView {
    public var session: RemoteDesktopSession?

    private let frameView = RemoteDesktopFrameView()
    private let cursorView = NSImageView()
    private var framebufferSize: CGSize = .zero
    private var lastCursorCGImage: CGImage?
    private var cursorPosition = CGPoint.zero
    private var cursorPixelSize = CGSize.zero
    private var scrollAccumulator = RemoteDesktopCanvasGeometry.ScrollAccumulator()
    private var lastNormalized = CGPoint(x: 0.5, y: 0.5)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        addSubview(frameView)
        cursorView.isHidden = true
        addSubview(cursorView)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved],
            owner: self,
            userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isFlipped: Bool { true }

    /// A desktop in a hidden page draws nothing until it shows again, and
    /// then starts from the latest frame.
    override public func viewDidHide() {
        super.viewDidHide()
        session?.stopObservingFrames(by: self)
    }

    override public func viewDidUnhide() {
        super.viewDidUnhide()
        if let session { follow(session) }
    }

    func follow(_ session: RemoteDesktopSession) {
        if let previous = self.session, previous !== session { previous.stopObservingFrames(by: self) }
        self.session = session
        guard !isHiddenOrHasHiddenAncestor else { return }
        session.observeFrames(
            by: self,
            frame: { [weak self] picture, size in self?.applyFrame(picture, framebufferSize: size) },
            cursor: { [weak self] cursor in self?.applyCursor(cursor) }
        )
        applyFrame(session.framePicture, framebufferSize: session.framebufferSize)
        applyCursor(session.remoteCursor)
    }

    func applyFrame(_ picture: RemoteDesktopPicture?, framebufferSize: CGSize) {
        if let picture { frameView.show(picture) }
        guard framebufferSize != self.framebufferSize else { return }
        self.framebufferSize = framebufferSize
        needsLayout = true
    }

    func applyCursor(_ cursor: RemoteCursorInfo?) {
        if let cursor, cursor.visible, let image = cursor.image {
            if image !== lastCursorCGImage {
                lastCursorCGImage = image
                cursorView.image = NSImage(cgImage: image, size: .zero)
            }
            cursorView.isHidden = false
            cursorPosition = CGPoint(x: cursor.x, y: cursor.y)
            cursorPixelSize = CGSize(width: max(CGFloat(cursor.width), 1), height: max(CGFloat(cursor.height), 1))
        } else {
            lastCursorCGImage = nil
            cursorView.image = nil
            cursorView.isHidden = true
        }
        needsLayout = true
    }

    var imageRect: CGRect {
        RemoteDesktopCanvasGeometry.aspectFitRect(framebuffer: framebufferSize, in: bounds)
    }

    public override func layout() {
        super.layout()
        let rect = imageRect
        frameView.frame = rect
        if !cursorView.isHidden {
            cursorView.frame = RemoteDesktopCanvasGeometry.cursorFrame(
                position: cursorPosition,
                pixelSize: cursorPixelSize,
                framebuffer: framebufferSize,
                in: rect
            )
        }
    }

    private func normalizedPoint(_ event: NSEvent) -> CGPoint? {
        let location = convert(event.locationInWindow, from: nil)
        return RemoteDesktopCanvasGeometry.normalizedPoint(location: location, in: imageRect, framebuffer: framebufferSize)
    }

    public override func mouseMoved(with event: NSEvent) {
        guard let point = normalizedPoint(event) else { return }
        lastNormalized = point
        session?.pointerMoved(normalizedX: point.x, normalizedY: point.y)
    }

    private func buttonEvent(_ button: MouseButton, isDown: Bool, event: NSEvent) {
        let point = normalizedPoint(event) ?? lastNormalized
        window?.makeFirstResponder(self)
        session?.pointerButton(button, isDown: isDown, normalizedX: point.x, normalizedY: point.y)
    }

    private func dragEvent(_ event: NSEvent) {
        guard let point = normalizedPoint(event) else { return }
        lastNormalized = point
        session?.pointerMoved(normalizedX: point.x, normalizedY: point.y)
    }

    public override func mouseDown(with event: NSEvent) { buttonEvent(.left, isDown: true, event: event) }
    public override func mouseUp(with event: NSEvent) { buttonEvent(.left, isDown: false, event: event) }
    public override func mouseDragged(with event: NSEvent) { dragEvent(event) }
    public override func rightMouseDown(with event: NSEvent) { buttonEvent(.right, isDown: true, event: event) }
    public override func rightMouseUp(with event: NSEvent) { buttonEvent(.right, isDown: false, event: event) }
    public override func rightMouseDragged(with event: NSEvent) { dragEvent(event) }
    public override func otherMouseDown(with event: NSEvent) {
        buttonEvent(event.buttonNumber == 2 ? .middle : event.buttonNumber == 3 ? .back : .forward, isDown: true, event: event)
    }
    public override func otherMouseUp(with event: NSEvent) {
        buttonEvent(event.buttonNumber == 2 ? .middle : event.buttonNumber == 3 ? .back : .forward, isDown: false, event: event)
    }
    public override func otherMouseDragged(with event: NSEvent) { dragEvent(event) }

    public override func scrollWheel(with event: NSEvent) {
        guard let point = normalizedPoint(event) else { return }
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? RemoteDesktopCanvasGeometry.scrollTickPoints : 1
        guard let ticks = scrollAccumulator.accumulate(
            dx: event.scrollingDeltaX * scale,
            dy: event.scrollingDeltaY * scale
        ) else { return }
        session?.scrolled(deltaX: ticks.dx, deltaY: ticks.dy, normalizedX: point.x, normalizedY: point.y)
    }

    public override func keyDown(with event: NSEvent) {
        forward(event, isDown: true)
    }

    public override func keyUp(with event: NSEvent) {
        forward(event, isDown: false)
    }

    public override func flagsChanged(with event: NSEvent) {
        let keyCode = event.keyCode
        let down: Bool = switch keyCode {
        case 56, 60: event.modifierFlags.contains(.shift)
        case 58, 61: event.modifierFlags.contains(.option)
        case 59, 62: event.modifierFlags.contains(.control)
        case 55, 54: event.modifierFlags.contains(.command)
        case 57: event.modifierFlags.contains(.capsLock)
        default: false
        }
        let characters = event.characters ?? ""
        let keySym = RemoteDesktopKeymap.keySym(forKeyCode: keyCode, characters: characters)
        session?.keyPressed(keyCode: keyCode, keySym: keySym, characters: characters, isDown: down)
    }

    private func forward(_ event: NSEvent, isDown: Bool) {
        guard let session else { return }
        let characters = event.characters ?? ""
        let modifiers = event.modifierFlags
        if !characters.isEmpty,
           !modifiers.contains(.control), !modifiers.contains(.command), !modifiers.contains(.option)
        {
            if isDown { session.typeText(characters) }
            return
        }
        let keySym = RemoteDesktopKeymap.keySym(forKeyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "")
        session.keyPressed(keyCode: event.keyCode, keySym: keySym, characters: characters, isDown: isDown)
    }

    public override func insertText(_ insertString: Any) {
        if let string = insertString as? String {
            session?.typeText(string)
        }
    }

    public override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(NSResponder.deleteBackward(_:)):
            session?.sendKeys(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.backspace))
        case #selector(NSResponder.deleteForward(_:)):
            session?.sendKeys(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.deleteForward))
        case #selector(NSResponder.insertNewline(_:)):
            session?.sendKeys(RemoteDesktopSpecialKeys.click(RemoteDesktopSpecialKeys.return))
        default:
            super.doCommand(by: selector)
        }
    }
}
#endif
