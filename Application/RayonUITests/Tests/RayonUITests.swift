import XCTest

/// Drives the installed iOS app (bundle `me.mizorewww.rayon`). Each test attaches
/// screenshots to the result bundle.
@MainActor
final class RayonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "me.mizorewww.rayon")
        // Skip the first-launch agreement through the argument domain; nothing
        // is written to the app's stored defaults.
        app.launchArguments += ["-licenseAgreed", "YES"]
        app.launch()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openSettings() {
        let more = app.tabBars.buttons["More"]
        if more.waitForExistence(timeout: 5) {
            more.tap()
            app.buttons["Settings"].firstMatch.tap()
        } else {
            // iPad: Settings is a row in the sidebar, not a button.
            let row = app.cells.containing(.staticText, identifier: "Settings").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "The sidebar lists Settings")
            row.tap()
        }
    }

    /// The Dashboard tab (iPhone) or sidebar row (iPad).
    private func openDashboard() {
        let tab = app.tabBars.buttons["Dashboard"]
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
        } else {
            let row = app.cells.containing(.staticText, identifier: "Dashboard").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "The sidebar lists Dashboard")
            row.tap()
        }
    }

    func testLaunchShowsHome() {
        XCTAssertTrue(app.staticTexts["Home"].firstMatch.waitForExistence(timeout: 10))
        screenshot("Home")
    }

    func testSettingsUseTheSharedLayout() {
        openSettings()
        let expected = ["General", "Connection", "Sync & Backup", "Text", "Colors", "Cursor", "Window",
                        "Mouse & Clipboard", "Keyboard", "Advanced", "About"]
        XCTAssertTrue(app.buttons["General"].firstMatch.waitForExistence(timeout: 5))
        for title in expected {
            let row = app.buttons[title].firstMatch
            if !row.exists { app.swipeUp() }
            XCTAssertTrue(row.exists, "Settings lists \(title)")
        }
        screenshot("Settings")
    }

    func testTextSettingsOfferInstalledFonts() {
        openSettings()
        app.buttons["Text"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Font"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Size"].firstMatch.exists)
        screenshot("Text")

        app.buttons["Built-in (JetBrains Mono)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Menlo"].firstMatch.waitForExistence(timeout: 5), "The picker lists installed fonts")
        screenshot("Font picker")
    }

    func testKeyboardShortcutsReadAsKeyCaps() {
        openSettings()
        let keyboard = app.buttons["Keyboard"].firstMatch
        if !keyboard.exists { app.swipeUp() }
        keyboard.tap()
        // The action is a menu of the others and the keys a recorder, so both are buttons.
        XCTAssertTrue(app.buttons["Copy"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["⌘C"].firstMatch.exists)
        screenshot("Keyboard")
    }

    /// Opens a Quick Connect session to a closed local port: the Ghostty terminal
    /// appears, reports the failed connection, and offers Reconnect.
    func testQuickConnectOpensTheGhosttyTerminal() {
        let field = app.textFields["ssh user@host -p 22"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("ssh test@127.0.0.1 -p 1\n")
        assertTerminalShows()
        screenshot("Terminal")
    }

    /// A terminal is in front, whose connection to the closed port failed.
    private func assertTerminalShows() {
        XCTAssertTrue(app.buttons["Find in Terminal"].firstMatch.waitForExistence(timeout: 15), "The terminal shows")
        XCTAssertTrue(app.buttons["Reconnect"].firstMatch.waitForExistence(timeout: 15), "The closed session offers Reconnect")
    }

    /// A tab dragged over another takes its place.
    func testATerminalTabIsDraggedToAnotherPlace() {
        let field = app.textFields["ssh user@host -p 22"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("ssh test@127.0.0.1 -p 1\n")
        assertTerminalShows()
        // The page behind has a tab of the same name.
        app.navigationBars.buttons["More"].firstMatch.tap()
        app.buttons["New Terminal Tab"].firstMatch.tap()
        let tabs = app.buttons.matching(NSPredicate(format: "NOT label BEGINSWITH 'Close'"))
        let first = tabs.matching(NSPredicate(format: "label ENDSWITH 'Terminal 1'")).firstMatch
        let second = tabs.matching(NSPredicate(format: "label ENDSWITH 'Terminal 2'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 15), "The new terminal has a tab")
        XCTAssertLessThan(first.frame.minX, second.frame.minX)
        screenshot("Two terminals")
        // On a busy machine the tab follows the finger seconds later.
        first.press(forDuration: 2, thenDragTo: second, withVelocity: .slow, thenHoldForDuration: 5)
        screenshot("Dragged")
        XCTAssertLessThan(second.frame.minX, first.frame.minX, "The dragged tab is behind the other")
    }

    /// Creates the test server through the New Server sheet of whichever
    /// screen is showing, unless it is already stored.
    private func ensureServer(named name: String) {
        guard !app.staticTexts[name].firstMatch.exists else { return }
        app.buttons["New Server"].firstMatch.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        let address = app.textFields["Address"]
        address.tap()
        address.typeText("127.0.0.1")
        let port = app.textFields["Port"]
        port.tap()
        port.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "1")
        app.buttons["Add"].firstMatch.tap()
    }

    /// A server on Dashboard answers a tap: its actions are offered, and Open
    /// Terminal shows the terminal (to a closed local port here).
    func testAServerOnDashboardOpensItsTerminal() {
        let name = "UITest Server"
        XCTAssertTrue(app.staticTexts["Home"].firstMatch.waitForExistence(timeout: 10))
        openDashboard()
        ensureServer(named: name)
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 5), "Dashboard lists the server")
        let tile = app.staticTexts[name].firstMatch
        screenshot("Dashboard with a server")
        tile.tap()
        let open = app.buttons["Open Terminal"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "A tap on the server offers its actions")
        screenshot("Server actions")
        open.tap()
        assertTerminalShows()
        screenshot("Terminal of a server")
    }

    /// A tap on a server in the Servers tab's list opens its terminal (iPhone).
    func testAServerInTheListOpensItsTerminal() throws {
        let name = "UITest Server"
        let servers = app.tabBars.buttons["Servers"]
        try XCTSkipUnless(servers.waitForExistence(timeout: 5), "iPhone layout only")
        servers.tap()
        ensureServer(named: name)
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The list shows the server")
        screenshot("Servers")
        row.tap()
        assertTerminalShows()
        screenshot("Terminal from the list")
    }
}
