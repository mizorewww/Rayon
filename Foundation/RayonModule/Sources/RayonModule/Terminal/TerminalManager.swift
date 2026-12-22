//
//  TerminalManager.swift
//  RayonModule
//
//  Shared terminal session manager across macOS and iOS.
//

import Combine
import Foundation
import RayonTerminal

@MainActor
public final class TerminalManager: ObservableObject {
    public static let shared = TerminalManager()

    private init() {}

    /// How a split lays out its panes: side by side, stacked, or in rows
    /// and columns (see `SplitGrid`).
    public enum SplitOrientation: String, CaseIterable, Sendable {
        case horizontal
        case vertical
        case grid

        /// The layout the orientation switch moves to: side by side, then
        /// stacked, then a grid, then side by side again.
        public var next: SplitOrientation {
            switch self {
            case .horizontal: return .vertical
            case .vertical: return .grid
            case .grid: return .horizontal
            }
        }

        public var systemImage: String {
            switch self {
            case .horizontal: return "rectangle.split.2x1"
            case .vertical: return "rectangle.split.1x2"
            case .grid: return "square.grid.2x2"
            }
        }

        public var title: String {
            switch self {
            case .horizontal: return String(localized: "Side by Side", bundle: .module)
            case .vertical: return String(localized: "Stacked", bundle: .module)
            case .grid: return String(localized: "Grid", bundle: .module)
            }
        }
    }

    public struct SplitGroup: Identifiable, Equatable {
        public var id: UUID = .init()
        public var memberIDs: [TerminalContext.ID]
        public var orientation: SplitOrientation = .horizontal

        public init(id: UUID = .init(), memberIDs: [TerminalContext.ID], orientation: SplitOrientation = .horizontal) {
            self.id = id
            self.memberIDs = memberIDs
            self.orientation = orientation
        }
    }

    @Published public var sessionContexts: [TerminalContext] = [] {
        didSet { updateConnectedMachines() }
    }

    /// The servers a terminal is connected to.
    @Published public private(set) var connectedMachines: Set<RDMachine.ID> = []

    func updateConnectedMachines() {
        let connected = Set(sessionContexts.lazy.filter { $0.remoteType == .machine && $0.phase == .running }.map(\.machine.id))
        if connectedMachines != connected { connectedMachines = connected }
    }

    @Published public var splitGroups: [SplitGroup] = []
    public var onAutoOpen: ((TerminalContext) -> Void)?

    /// Tells of an event, with the program's own words when it sent some.
    public var onEvent: ((TerminalContext, TerminalEvent, _ message: String?) -> Void)?

    /// Tells that a terminal has nothing unseen any more: it was looked at,
    /// marked as read or muted.
    public var onSeen: ((TerminalContext) -> Void)?

    /// Opens a link the person clicked, or asks first.
    public var onLink: ((TerminalContext, _ address: String) -> Void)?

    /// Asks the person; a question dropped unanswered is refused.
    public var onClipboardQuestion: ((TerminalContext, TerminalClipboardQuestion) -> Void)?

    public func createSession(
        withMachineObject machine: RDMachine,
        resuming uuSession: UInt32? = nil,
        completion: @escaping (TerminalContext) -> Void = { _ in }
    ) {
        let context = TerminalContext(machine: machine, resuming: uuSession)
        sessionContexts.append(context)
        Telemetry.record(.feature(.terminalSessionsOpened))
        RayonStore.shared.storeRecentIfNeeded(from: machine.id)
        completion(context)
    }

    @discardableResult
    public func createSession(withCommand command: SSHCommandReader) -> TerminalContext {
        let context = TerminalContext(command: command)
        sessionContexts.append(context)
        Telemetry.record(.feature(.terminalSessionsOpened))
        RayonStore.shared.storeRecentIfNeeded(from: command)
        return context
    }

    @discardableResult
    public func createLocalSession() -> TerminalContext {
        let context = TerminalContext(localShell: true)
        sessionContexts.append(context)
        Telemetry.record(.feature(.terminalSessionsOpened))
        return context
    }

    public func sessionAlive(forContext contextId: TerminalContext.ID) -> Bool {
        !(sessionContexts.first { $0.id == contextId }?.closed ?? true)
    }

    public func closeSession(withMachineID machineId: RDMachine.ID) {
        if let index = sessionContexts.firstIndex(where: { $0.machine.id == machineId }) {
            let context = sessionContexts.remove(at: index)
            removeFromSplitGroups(context.id)
            context.shutdown()
        }
    }

    public func closeSession(withContextID contextId: TerminalContext.ID) {
        if let index = sessionContexts.firstIndex(where: { $0.id == contextId }) {
            let context = sessionContexts.remove(at: index)
            removeFromSplitGroups(context.id)
            context.shutdown()
        }
    }

    // MARK: - Closing with a way back

    /// The terminal closed last. Its session lives on until the chance to
    /// take it back is over.
    public struct ClosedTerminal: Equatable {
        public let context: TerminalContext
        fileprivate let index: Int
        fileprivate let split: SplitGroup?

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.context == rhs.context }
    }

    @Published public private(set) var closedLast: ClosedTerminal?
    /// Waits until the chance to take it back is over.
    private var undoEnd: Task<Void, Never>?
    public nonisolated static let undoTime: Duration = .seconds(8)

    public func closeWithUndo(_ id: TerminalContext.ID) {
        guard let index = sessionContexts.firstIndex(where: { $0.id == id }) else { return }
        forgetClosed()
        closedLast = ClosedTerminal(context: sessionContexts[index], index: index, split: splitGroup(containing: id))
        sessionContexts.remove(at: index).setShown(false, focus: false)
        removeFromSplitGroups(id)
        undoEnd = Task {
            try? await Task.sleep(for: Self.undoTime)
            if !Task.isCancelled { forgetClosed() }
        }
    }

    /// Puts the terminal closed last back where it was.
    @discardableResult
    public func reopenClosed() -> TerminalContext? {
        guard let closed = closedLast else { return nil }
        undoEnd?.cancel()
        closedLast = nil
        sessionContexts.insert(closed.context, at: min(closed.index, sessionContexts.count))
        if let split = closed.split, let position = split.memberIDs.firstIndex(of: closed.context.id) {
            let open = Set(sessionContexts.map(\.id))
            let before = split.memberIDs[..<position].last { open.contains($0) }
            let after = split.memberIDs[(position + 1)...].first { open.contains($0) }
            // Unless that pane has joined another split since.
            if let anchor = before ?? after, splitGroup(containing: anchor)?.memberIDs.allSatisfy(split.memberIDs.contains) ?? true {
                groupSessions(anchorID: anchor, newID: closed.context.id, orientation: split.orientation, insertBeforeAnchor: before == nil)
            }
        }
        return closed.context
    }

    /// Ends the session of the terminal closed last.
    public func forgetClosed() {
        undoEnd?.cancel()
        closedLast?.context.shutdown()
        closedLast = nil
    }

    public func closeAll() {
        forgetClosed()
        for context in sessionContexts {
            context.shutdown()
        }
        sessionContexts = []
        splitGroups = []
    }

    public func splitGroup(containing id: TerminalContext.ID) -> SplitGroup? {
        splitGroups.first { $0.memberIDs.contains(id) }
    }

    public func groupSessions(
        anchorID: TerminalContext.ID,
        newID: TerminalContext.ID,
        orientation: SplitOrientation,
        insertBeforeAnchor: Bool = false
    ) {
        guard anchorID != newID else { return }
        splitGroups.group(anchorID: anchorID, newID: newID, orientation: orientation, insertBeforeAnchor: insertBeforeAnchor)

        // Keep grouped tabs adjacent in `sessionContexts` in the exact order of `memberIDs`.
        if let group = splitGroup(containing: anchorID) {
            alignSessionOrder(for: group)
        }
    }

    public func setSplitOrientation(for contextID: TerminalContext.ID, orientation: SplitOrientation) {
        guard let idx = splitGroups.firstIndex(where: { $0.memberIDs.contains(contextID) }) else { return }
        splitGroups[idx].orientation = orientation
    }

    public func ungroupSession(_ id: TerminalContext.ID) {
        removeFromSplitGroups(id)
    }

    private func removeFromSplitGroups(_ id: TerminalContext.ID) {
        splitGroups.removeMember(id)
    }

    private func alignSessionOrder(for group: SplitGroup) {
        guard let firstAnchorIdx = sessionContexts.firstIndex(where: { group.memberIDs.contains($0.id) }) else { return }
        let memberSet = Set(group.memberIDs)
        let orderedMembers = group.memberIDs.compactMap { id in sessionContexts.first { $0.id == id } }
        var remaining = sessionContexts
        remaining.removeAll { memberSet.contains($0.id) }
        let insertIndex = min(firstAnchorIdx, remaining.count)
        remaining.insert(contentsOf: orderedMembers, at: insertIndex)
        sessionContexts = remaining
    }

    public func moveSession(fromID: TerminalContext.ID, toID: TerminalContext.ID) {
        guard fromID != toID,
              let fromIndex = sessionContexts.firstIndex(where: { $0.id == fromID }),
              let toIndex = sessionContexts.firstIndex(where: { $0.id == toID })
        else { return }
        var updated = sessionContexts
        let item = updated.remove(at: fromIndex)
        updated.insert(item, at: toIndex)
        sessionContexts = updated

        if let gIdx = splitGroups.firstIndex(where: { $0.memberIDs.contains(fromID) && $0.memberIDs.contains(toID) }),
           let mFrom = splitGroups[gIdx].memberIDs.firstIndex(of: fromID),
           let mTo = splitGroups[gIdx].memberIDs.firstIndex(of: toID)
        {
            let mItem = splitGroups[gIdx].memberIDs.remove(at: mFrom)
            splitGroups[gIdx].memberIDs.insert(mItem, at: mTo)
        }
    }
}

/// Splits as plain data: which tabs share a split, by ID. Every tab can
/// join any split, whichever server it is connected to.
public extension Array where Element == TerminalManager.SplitGroup {
    func group(containing id: UUID) -> TerminalManager.SplitGroup? {
        first { $0.memberIDs.contains(id) }
    }

    /// Puts `newID` next to `anchorID` (after it, or before it), taking it
    /// out of any split it was in. The anchor's split takes `orientation`;
    /// when the anchor is on its own, the two start a new split.
    mutating func group(
        anchorID: UUID,
        newID: UUID,
        orientation: TerminalManager.SplitOrientation,
        insertBeforeAnchor: Bool = false
    ) {
        guard anchorID != newID else { return }
        removeMember(newID)
        if let idx = firstIndex(where: { $0.memberIDs.contains(anchorID) }) {
            var group = self[idx]
            group.orientation = orientation
            if let anchorPos = group.memberIDs.firstIndex(of: anchorID) {
                group.memberIDs.insert(newID, at: insertBeforeAnchor ? anchorPos : anchorPos + 1)
            } else {
                group.memberIDs.append(newID)
            }
            self[idx] = group
        } else {
            let members = insertBeforeAnchor ? [newID, anchorID] : [anchorID, newID]
            append(TerminalManager.SplitGroup(memberIDs: members, orientation: orientation))
        }
    }

    /// Takes `id` out of its split; a split left with one tab ends.
    mutating func removeMember(_ id: UUID) {
        for idx in indices.reversed() {
            self[idx].memberIDs.removeAll { $0 == id }
            if self[idx].memberIDs.count < 2 {
                remove(at: idx)
            }
        }
    }

    /// The tabs shown with `focusedID` in front, in split order, among the
    /// tabs still open (`openIDs`): its split, or the tab alone.
    func visiblePaneIDs(focusedID: UUID, openIDs: [UUID]) -> [UUID] {
        if let group = group(containing: focusedID) {
            let open = Set(openIDs)
            let matched = group.memberIDs.filter { open.contains($0) }
            if matched.count >= 2 { return matched }
        }
        return [focusedID]
    }
}

/// Where the panes of a grid split go: as many columns as rows, or one
/// more column, filled row by row; the last row may be short, and its
/// panes share its width.
public enum SplitGrid {
    /// The columns and rows for `count` panes: 2 → 2×1, 3 and 4 → 2×2,
    /// 5 and 6 → 3×2, 7 to 9 → 3×3.
    public static func dimensions(for count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (0, 0) }
        var columns = 1
        while columns * columns < count { columns += 1 }
        let rows = (count + columns - 1) / columns
        return (columns, rows)
    }

    /// `items` cut into the grid's rows, in order.
    public static func rows<T>(_ items: [T]) -> [[T]] {
        let columns = dimensions(for: items.count).columns
        guard columns > 0 else { return [] }
        return stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0 ..< Swift.min($0 + columns, items.count)])
        }
    }
}
