//
//  ToolbarOverflowMenu+macOS.swift
//  Rayon
//
//  What the toolbar's [»] menu offers for a slot that does not fit: SwiftUI
//  puts a slot in the toolbar as one custom view, which NSToolbar can only
//  show as one item. Each control carries an anchor saying what it is in a
//  menu; the menu is made of the anchors when it opens.
//

#if os(macOS)
    import AppKit
    import SwiftUI

    /// The target of a menu item that runs a closure.
    private final class MenuAction: NSObject {
        private let run: () -> Void

        init(_ run: @escaping () -> Void) { self.run = run }

        @objc func runClosure() { run() }
    }

    extension NSMenuItem {
        convenience init(verbatim title: String, systemImage: String? = nil, isEnabled: Bool = true, isSelected: Bool = false, run: @escaping () -> Void) {
            let action = MenuAction(run)
            self.init(title: title, action: #selector(MenuAction.runClosure), keyEquivalent: "")
            target = action
            // Held here, as an item does not hold its target; a copy, which
            // NSToolbar makes of every item for the [»] menu, holds it too.
            representedObject = action
            image = systemImage.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            self.isEnabled = isEnabled
            state = isSelected ? .on : .off
        }

        convenience init(_ title: LocalizedStringResource, isSelected: Bool = false, run: @escaping () -> Void) {
            self.init(verbatim: String(localized: title), isSelected: isSelected, run: run)
        }
    }

    extension View {
        /// What this toolbar control is in the overflow menu. Every control in
        /// a toolbar slot needs one, or a narrow window loses it.
        func toolbarOverflowItem(_ makeItem: @escaping () -> NSMenuItem) -> some View {
            background(ToolbarOverflowAnchor(makeItem: makeItem))
        }

        /// A control that opens a menu, or a choice of several.
        func toolbarOverflowMenu(_ title: String, systemImage: String? = nil, _ items: @escaping () -> [NSMenuItem]) -> some View {
            toolbarOverflowItem {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.image = systemImage.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                item.submenu = NSMenu(title: title)
                item.submenu?.autoenablesItems = false
                item.submenu?.items = items()
                return item
            }
        }
    }

    private struct ToolbarOverflowAnchor: NSViewRepresentable {
        let makeItem: () -> NSMenuItem

        func makeNSView(context _: Context) -> ToolbarOverflowAnchorView { ToolbarOverflowAnchorView(makeItem: makeItem) }
        func updateNSView(_ view: ToolbarOverflowAnchorView, context _: Context) { view.makeItem = makeItem }
    }

    private final class ToolbarOverflowAnchorView: NSView {
        var makeItem: () -> NSMenuItem

        init(makeItem: @escaping () -> NSMenuItem) {
            self.makeItem = makeItem
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override func hitTest(_: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    /// The overflow menu of one toolbar slot.
    @MainActor
    final class ToolbarOverflowMenu: NSObject, NSMenuDelegate {
        private let item = NSMenuItem()
        private weak var slot: NSView?

        override init() {
            super.init()
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.delegate = self
            item.submenu = menu
        }

        /// The item that stands for the controls in `slot`: the control itself
        /// when there is one, else a submenu of them. Nil when there is none.
        func menuItem(for slot: NSView?, title: String) -> NSMenuItem? {
            self.slot = slot
            let anchors = anchors
            guard let first = anchors.first?.makeItem() else { return nil }
            let isAlone = anchors.count == 1
            if isAlone, first.submenu == nil { return first }
            item.title = isAlone ? first.title : title
            item.image = isAlone ? first.image : nil
            item.submenu?.title = item.title
            return item
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            var items = anchors.map { $0.makeItem() }
            if items.count == 1, let submenu = items[0].submenu {
                items = submenu.items
                submenu.removeAllItems()
            }
            menu.items = items
        }

        /// From left to right.
        private var anchors: [ToolbarOverflowAnchorView] {
            guard let slot else { return [] }
            func collect(in view: NSView) -> [ToolbarOverflowAnchorView] {
                if view.isHidden { return [] }
                return (view as? ToolbarOverflowAnchorView).map { [$0] } ?? view.subviews.flatMap(collect)
            }
            return collect(in: slot)
                .map { (x: slot.convert(NSPoint.zero, from: $0).x, anchor: $0) }
                .sorted { $0.x < $1.x }
                .map(\.anchor)
        }
    }

#endif
