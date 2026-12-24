import RayonDesign
import SwiftUI

/// A shortcut in Settings: its name, what else has its keys, and the keys. A
/// click on them records others; one that was changed has a way back.
public struct ShortcutRow<Name: View>: View {
    private let steps: [String]
    private let usedBy: [String]
    @Binding private var isRecording: Bool
    private let accepts: (String) -> Bool
    /// Nil when the keys cannot be recorded here; a click opens `edit`.
    private let record: ((String) -> Void)?
    private let edit: () -> Void
    private let clear: () -> Void
    private let reset: (() -> Void)?
    private let name: Name

    init(
        steps: [String],
        usedBy: [String],
        isRecording: Binding<Bool>,
        accepts: @escaping (String) -> Bool = { _ in true },
        record: ((String) -> Void)?,
        edit: @escaping () -> Void = {},
        clear: @escaping () -> Void,
        reset: (() -> Void)?,
        @ViewBuilder name: () -> Name
    ) {
        self.steps = steps
        self.usedBy = usedBy
        _isRecording = isRecording
        self.accepts = accepts
        self.record = record
        self.edit = edit
        self.clear = clear
        self.reset = reset
        self.name = name()
    }

    /// An app command's: its keys must hold ⌘ or ⌃ or be a function key, as
    /// the others type text.
    public init(
        _ keys: KeyCombination?,
        usedBy: [String],
        isRecording: Binding<Bool>,
        set: @escaping (KeyCombination?) -> Void,
        reset: (() -> Void)?,
        @ViewBuilder name: () -> Name
    ) {
        self.init(
            steps: keys.map { [$0.rawValue] } ?? [],
            usedBy: usedBy,
            isRecording: isRecording,
            accepts: { KeyCombination(rawValue: $0)?.typesText == false },
            record: { set(KeyCombination(rawValue: $0)) },
            clear: { set(nil) },
            reset: reset,
            name: name
        )
    }

    public var body: some View {
        LabeledContent {
            HStack(spacing: RX.Space.s2) {
                if let reset, !isRecording {
                    Button(action: reset) {
                        Label(.init("Restore Default", bundle: .module), systemImage: "arrow.uturn.backward")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(.init("Restore the default", bundle: .module))
                }
                if let record {
                    ShortcutRecorder(steps: steps, isRecording: $isRecording, accepts: accepts, record: record, clear: clear)
                } else {
                    Button(action: edit) { ShortcutCaps(steps: steps, records: false) }
                        .buttonStyle(.plain)
                        .help(Text("Edit in the advanced editor", bundle: .module))
                }
            }
        } label: {
            name
            if !usedBy.isEmpty {
                Text("Also used by \(usedBy.formatted(.list(type: .and)))", bundle: .module)
                    .foregroundStyle(Color.rxWarning)
            }
        }
    }
}
