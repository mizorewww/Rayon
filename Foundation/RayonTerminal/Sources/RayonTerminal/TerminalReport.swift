import Foundation
import GhosttyTerminal

/// What a terminal tells the app besides its output, title and bell.
public enum TerminalReport: Equatable, Sendable {
    /// How far a program is with its work (OSC 9;4); nil when it is done.
    case progress(TerminalProgress?)
    /// Only from a shell with Ghostty's integration.
    case commandFinished(exitCode: Int?, duration: Duration)
    /// A program's message to the person (OSC 9 or OSC 777).
    case message(String)
    /// The person ⌘-clicked a link.
    case link(String)
}

public struct TerminalProgress: Equatable, Sendable {
    public enum State: Sendable {
        case running
        case paused
        case failed
    }

    public var state: State
    /// Nil when the program does not say how far it is.
    public var percent: Int?

    public init(state: State = .running, percent: Int? = nil) {
        self.state = state
        self.percent = percent
    }

    init?(_ state: TerminalProgressState, percent: Int?) {
        switch state {
        case .remove: return nil
        case .set: self.init(percent: percent ?? 0)
        case .indeterminate: self.init()
        case .pause: self.init(state: .paused, percent: percent)
        case .error: self.init(state: .failed, percent: percent)
        }
    }
}
