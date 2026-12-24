import RayonDesign
import SwiftUI

/// A real terminal, connected to nothing, showing a fixed sample: the
/// settings' font, ligatures, colors and cursor as the terminal draws them.
/// It shares every terminal's configuration, so it follows each change once
/// it is applied.
struct TerminalPreview: View {
    let terminal: RayonTerminalView

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
        terminal
            // Nothing typed here goes anywhere; keep the keyboard out of it.
            .allowsHitTesting(false)
            .accessibilityLabel(Text("Terminal preview", bundle: .module))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.rxHairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 3)
    }

    static func makeTerminal() -> RayonTerminalView {
        let terminal = RayonTerminalView()
        terminal.write(sample)
        return terminal
    }

    /// Text, the 16 palette colors, bold and italic, a selection-like
    /// inverse run, ligatures and single-stroke box drawing, then a prompt.
    /// No line has more than the 47 columns of the smallest Settings window.
    static let sample: String = {
        let esc = "\u{1B}["
        var lines: [String] = []
        lines.append("\(esc)1;32mrayon@server\(esc)0m:\(esc)1;34m~/project\(esc)0m$ ls --color")
        lines.append("\(esc)34mSources\(esc)0m  \(esc)32mbuild.sh\(esc)0m  README.md  \(esc)36mlink\(esc)0m -> \(esc)35mtarget\(esc)0m")
        lines.append((0 ..< 8).map { "\(esc)\(30 + $0)m██\(esc)0m" }.joined() + "  " + (0 ..< 8).map { "\(esc)\(90 + $0)m██\(esc)0m" }.joined())
        lines.append("\(esc)1mBold\(esc)0m \(esc)3mItalic\(esc)0m \(esc)1;3mBold italic\(esc)0m \(esc)4mUnderline\(esc)0m \(esc)2mFaint\(esc)0m \(esc)7mInverse\(esc)0m")
        lines.append("-> => != === <= >= && |> </> ┌─┬─┐ ░▒▓ λ ✓ 中文")
        lines.append("\(esc)1;32mrayon@server\(esc)0m:\(esc)1;34m~/project\(esc)0m$ ")
        return lines.joined(separator: "\r\n")
    }()
}

/// The preview above the pages it wraps, while `isShown`, folded away when
/// its disclosure is closed. Pauses Ghostty's `SharedDisplayLink` whenever
/// hidden, collapsed, or in an inactive/background window.
private struct TerminalPreviewSlot: ViewModifier {
    let isShown: Bool
    @AppStorage("TerminalSettingsShowsPreview") private var isExpanded = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var appearsActive
    @State private var terminal: RayonTerminalView?

    // The height is six lines in the default font, which UIKit's terminal
    // draws larger, and the padding. In a compact width the lines wrap and
    // six do not show them all, so the preview leaves the room to the page.
    #if os(macOS)
        private static let horizontalInset: CGFloat = 20
        private let previewHeight: CGFloat = 134
    #else
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        private static let horizontalInset: CGFloat = 16
        private var previewHeight: CGFloat {
            horizontalSizeClass == .compact ? 132 : 152
        }
    #endif

    private var shouldRender: Bool {
        isShown && isExpanded && scenePhase == .active && appearsActive
    }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if isShown {
                DisclosureGroup(isExpanded: $isExpanded) {
                    if let terminal {
                        TerminalPreview(terminal: terminal)
                            .frame(height: previewHeight)
                            .padding(.top, 6)
                    }
                } label: {
                    Text("Preview", bundle: .module)
                        .font(.headline)
                }
                .padding(.horizontal, Self.horizontalInset)
                .padding(.top, 12)
                .padding(.bottom, 4)
            }
            content
        }
        #if os(iOS)
        .background(RXBackdrop().ignoresSafeArea())
        #endif
        .onChange(of: isShown && isExpanded, initial: true) { _, visible in
            if visible, terminal == nil {
                terminal = TerminalPreview.makeTerminal()
            }
            terminal?.setActive(shouldRender, focus: false)
        }
        .onChange(of: shouldRender) { _, active in
            terminal?.setActive(active, focus: false)
        }
        .onDisappear {
            terminal?.setActive(false, focus: false)
        }
    }
}

public extension View {
    /// The live terminal preview above these terminal settings pages while
    /// `isShown`; see `TerminalSettingsCategory.previews`.
    func terminalPreview(isShown: Bool) -> some View {
        modifier(TerminalPreviewSlot(isShown: isShown))
    }
}
