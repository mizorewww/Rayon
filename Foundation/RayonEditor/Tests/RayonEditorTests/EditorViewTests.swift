#if os(macOS)
import CodeEditSourceEditor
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
}
#endif
