#if os(macOS)
@testable import CodeEditSourceEditor
import CodeEditTextView
@testable import RayonEditor
import XCTest

/// The Mac editor comes up with Rayon's theme: CodeEditSourceEditor reads
/// the theme background's brightness, which AppKit refuses (and traps on)
/// for a colour outside an RGB space.
@MainActor
final class EditorViewTests: XCTestCase {
    func testTheThemeBackgroundHasABrightness() {
        XCTAssertGreaterThan(EditorTheme.rayon(dark: false).background.brightnessComponent, 0.5)
        XCTAssertLessThan(EditorTheme.rayon(dark: true).background.brightnessComponent, 0.5)
    }

    func testTheEditorViewLoads() {
        let text = "echo hello\n"
        for wrapsLines in [false, true] {
            let controller = TextViewController(
                string: text,
                language: EditorLanguage.bash.codeLanguage,
                configuration: CodeEditor.configuration(for: text, wrapsLines: wrapsLines, fontSize: 13, dark: false),
                cursorPositions: []
            )
            controller.loadView()
            controller.viewDidLoad()
            XCTAssertNotNil(controller.textView)
        }
    }

    /// Text the binding gets after the editor is made (a snippet read on
    /// appear) shows in the editor.
    func testTextFromOutsideReachesTheEditor() {
        let sync = EditorTextSync()
        let controller = TextViewController(
            string: "",
            language: EditorLanguage.bash.codeLanguage,
            configuration: CodeEditor.configuration(for: "", wrapsLines: true, fontSize: 13, dark: false),
            cursorPositions: [],
            coordinators: [sync]
        )
        controller.loadView()
        sync.show("echo hello-snippet; uname -s")
        XCTAssertEqual(controller.text, "echo hello-snippet; uname -s")

        // Editor-originated updates recorded via `noteEditorDidChange` short-circuit
        // without calling `setText` or re-reading `NSTextStorage`.
        let typed = "echo edited\n"
        sync.noteEditorDidChange(typed)
        sync.show(typed)
        XCTAssertEqual(controller.text, "echo hello-snippet; uname -s")
    }

    /// No row of a wrapped line draws the start of the next one as well.
    func testARowOfAWrappedLineEndsWithItsOwnText() {
        let text = String(repeating: "word ", count: 100)
        let rows = EditorRows()
        let controller = TextViewController(
            string: text,
            language: EditorLanguage.plain.codeLanguage,
            configuration: CodeEditor.configuration(for: text, wrapsLines: true, fontSize: 13, dark: false),
            cursorPositions: [],
            coordinators: [rows]
        )
        controller.loadView()
        controller.view.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
        controller.view.layoutSubtreeIfNeeded()
        controller.textView.layoutManager.layoutLines(in: controller.view.bounds)

        let widths = controller.textView.subviews.compactMap { ($0 as? LineFragmentView)?.frame.width }
        XCTAssertGreaterThan(widths.count, 3)
        XCTAssertLessThanOrEqual(widths.max() ?? 0, 400)
    }

    /// The find bar covers no line of a text that is shorter than the page.
    func testTheFindBarMakesRoomForItselfAboveTheText() {
        let controller = TextViewController(
            string: "one\n",
            language: EditorLanguage.plain.codeLanguage,
            configuration: CodeEditor.configuration(for: "", wrapsLines: false, fontSize: 13, dark: false),
            cursorPositions: []
        )
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 600, height: 400))
        controller.findViewController?.showFindPanel(animated: false)
        // The room was taken back when the text got another size.
        controller.setText("one\ntwo\n")
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(controller.scrollView.contentInsets.top, 20)
        XCTAssertEqual(controller.scrollView.contentView.bounds.minY, -controller.scrollView.contentInsets.top)
    }
}
#endif
