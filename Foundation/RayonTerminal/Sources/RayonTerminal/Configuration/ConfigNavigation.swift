import Observation

/// Which category Settings shows, and the ones it showed before. Uses Swift
/// Observation so navigating fires a single targeted update instead of three
/// separate `@Published` `objectWillChange` broadcasts.
@MainActor @Observable
public final class ConfigNavigation {
    @ObservationIgnored public var onSelect: ((String) -> Void)?
    public private(set) var selection: String
    /// What the page in front lists, for a page with a search of its own.
    public var pageSearch = ""
    private var history: [String]
    private var index = 0

    public init(_ selection: String = "general", onSelect: ((String) -> Void)? = nil) {
        self.selection = selection
        self.onSelect = onSelect
        history = [selection]
    }

    public func go(_ id: String) {
        guard id != selection else { return }
        history = Array(history.prefix(index + 1)) + [id]
        index = history.count - 1
        selection = id
        onSelect?(id)
    }

    public var canGoBack: Bool {
        index > 0
    }

    public var canGoForward: Bool {
        index + 1 < history.count
    }

    public func step(_ delta: Int) {
        let next = index + delta
        guard history.indices.contains(next) else { return }
        index = next
        selection = history[next]
        onSelect?(selection)
    }
}
