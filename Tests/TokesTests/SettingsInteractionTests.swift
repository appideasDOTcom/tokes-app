import AppKit
import Combine
import SwiftUI
import ViewInspector
import XCTest

@testable import Tokes

extension Inspection: InspectionEmissary {}

/// Reference cell for values a @Sendable inspection closure must hand back.
private final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Drives SettingsView's real controls — taps, toggles, text input, and the
/// async Test Connection flows — via ViewInspector. Stateful tests host the
/// view in a windowless NSHostingController, so nothing here can order a
/// window front or steal focus.
final class SettingsInteractionTests: XCTestCase {
    static let keychainService = "com.appideas.tokes.tests"

    private var bookmarksName: String!
    private var bookmarks: UserDefaults!
    private var hosts: [NSViewController] = []
    private var tempDirs: [URL] = []

    override func setUp() {
        super.setUp()
        bookmarksName = "com.appideas.tokes.tests.interaction.\(UUID().uuidString)"
        bookmarks = UserDefaults(suiteName: bookmarksName)
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        hosts = []
        for dir in tempDirs { try? FileManager.default.removeItem(at: dir) }
        tempDirs = []
        CredentialsProvider.deleteManualToken(service: Self.keychainService,
                                              account: CopilotCredentialsProvider.manualAccount)
        UserDefaults.standard.removePersistentDomain(forName: bookmarksName)
        for key in [SettingsKeys.copilotEnabled, SettingsKeys.menuBarLabel,
                    SettingsKeys.showScopedWeekly, SettingsKeys.showSession,
                    SettingsKeys.copilotCredentialSource, SettingsKeys.refreshInterval] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    /// `claudeToken` stands in for the Claude Code sign-in. It is never
    /// optional here: the view's real loader reads the user's own keychain
    /// item, and several tests below press the Claude Test Connection button.
    private func settingsView(session: URLSession = .shared,
                              claudeToken: @escaping () throws -> String = { "tok" },
                              onChange: @escaping () -> Void = {}) -> SettingsView {
        SettingsView(onCredentialsChanged: onChange,
                     keychainService: Self.keychainService,
                     bookmarkDefaults: bookmarks,
                     testSession: session,
                     loadClaudeToken: claudeToken)
    }

    /// Installs the view in a hosting controller with no window, which is what
    /// makes @State live and .onAppear fire.
    @MainActor
    @discardableResult
    private func host(_ sut: SettingsView) -> NSHostingController<SettingsView> {
        let controller = NSHostingController(rootView: sut)
        controller.view.frame = NSRect(x: 0, y: 0, width: 460, height: 620)
        controller.view.layoutSubtreeIfNeeded()
        hosts.append(controller)
        return controller
    }

    /// One synchronous look at the live, hosted view.
    @MainActor
    private func visit(_ sut: SettingsView,
                       file: StaticString = #filePath, line: UInt = #line,
                       _ body: @escaping @MainActor @Sendable (InspectableView<ViewType.View<SettingsView>>) throws -> Void) {
        let exp = sut.inspection.inspect(function: #function, file: file, line: line) { view in
            try body(view)
        }
        wait(for: [exp], timeout: 5)
    }

    /// Spins the main run loop until the hosted view shows `text`, for results
    /// that arrive from an async Task.
    @MainActor
    private func awaitText(_ sut: SettingsView, _ text: String) -> Bool {
        for _ in 0..<80 {
            let found = Box(false)
            visit(sut) { view in
                found.value = (try? view.find(text: text)) != nil
            }
            if found.value { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return false
    }

    private func copilotToggle(in sut: SettingsView) throws -> InspectableView<ViewType.Toggle> {
        try sut.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string().contains("Copilot")
        })
    }

    // MARK: - Toggles and normalization (unhosted: bindings write straight to defaults)

    func testTappingTheCopilotToggleWritesTheDefault() throws {
        UserDefaults.standard.set(false, forKey: SettingsKeys.copilotEnabled)
        let sut = settingsView()
        try copilotToggle(in: sut).tap()
        XCTAssertTrue(UserDefaults.standard.bool(forKey: SettingsKeys.copilotEnabled))
    }

    func testTurningCopilotOffDropsACopilotMenuBarSelection() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(MenuBarLabel.copilot.rawValue, forKey: SettingsKeys.menuBarLabel)
        let sut = settingsView()
        try copilotToggle(in: sut).tap()
        try sut.inspect().form().callOnChange(oldValue: true, newValue: false, index: 0)
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.highest.rawValue)
    }

    func testTurningOffScopedWeeklyDropsAScopedSelection() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.showScopedWeekly)
        UserDefaults.standard.set(MenuBarLabel.weeklyScoped.rawValue, forKey: SettingsKeys.menuBarLabel)
        let sut = settingsView()
        try sut.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string().contains("model-specific")
        }).tap()
        // `index` counts the form's Bool `onChange` modifiers in source order:
        // 0 copilotEnabled, 1 showScopedWeekly, 2 showSession (SettingsView).
        try sut.inspect().form().callOnChange(oldValue: true, newValue: false, index: 1)
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.highest.rawValue)
    }

    func testTurningOffSessionDropsASessionSelection() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.showSession)
        UserDefaults.standard.set(MenuBarLabel.session.rawValue, forKey: SettingsKeys.menuBarLabel)
        let sut = settingsView()
        try sut.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string().contains("session limit")
        }).tap()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SettingsKeys.showSession))
        try sut.inspect().form().callOnChange(oldValue: true, newValue: false, index: 2)  // see index note above
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.highest.rawValue)
    }

    // MARK: - Source changes notify the app (unhosted)

    func testChangingTheCopilotSourceNotifies() throws {
        let notified = Box(0)
        let sut = settingsView { notified.value += 1 }
        try sut.inspect().form().callOnChange(
            oldValue: CopilotCredentialSource.manual.rawValue,
            newValue: CopilotCredentialSource.importedFile.rawValue, index: 0)
        XCTAssertEqual(notified.value, 1)
    }

    // MARK: - Launch at login goes through the seam (unhosted)

    func testLaunchAtLoginChangesGoThroughTheSeam() throws {
        let calls = Box<[Bool]>([])
        var sut = settingsView()
        sut.setLaunchAtLogin = { calls.value.append($0) }
        let toggle = try sut.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string() == "Launch at login"
        })
        try toggle.callOnChange(oldValue: false, newValue: true, index: 0)
        try toggle.callOnChange(oldValue: true, newValue: false, index: 0)
        XCTAssertEqual(calls.value, [true, false])
    }

    func testLaunchAtLoginFailureRereadsTheRealStatus() throws {
        let statusReads = Box(0)
        var sut = settingsView()
        sut.setLaunchAtLogin = { _ in throw CocoaError(.featureUnsupported) }
        sut.launchAtLoginStatus = { statusReads.value += 1; return false }
        try sut.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string() == "Launch at login"
        }).callOnChange(oldValue: false, newValue: true, index: 0)
        XCTAssertEqual(statusReads.value, 1)
    }

    // MARK: - Popover toolbar (unhosted; its actions are injected closures)

    func testPopoverToolbarButtonsInvokeTheirActions() throws {
        let taps = Box<[String]>([])
        let view = PopoverView(state: AppState(),
                               onHoverChanged: { _ in },
                               onSettings: { taps.value.append("settings") },
                               onRefresh: { taps.value.append("refresh") },
                               onQuit: { taps.value.append("quit") })
        for name in ["arrow.clockwise", "gearshape", "power"] {
            try view.inspect().find(ViewType.Button.self, where: {
                (try? $0.labelView().image().actualImage().name()) == name
            }).tap()
        }
        XCTAssertEqual(taps.value, ["refresh", "settings", "quit"])
    }

    // MARK: - Stateful flows (hosted)

    /// The Claude section is an explanation and a button — no picker, no
    /// token field, no import. Asserted on the live view because a control
    /// creeping back in is exactly what this would otherwise miss.
    func testTheClaudeSectionOffersNoCredentialControls() throws {
        UserDefaults.standard.set(false, forKey: SettingsKeys.copilotEnabled)
        let sut = settingsView()
        let view = try sut.inspect()
        XCTAssertNoThrow(try view.find(text: SettingsView.claudeConnectionHelp))
        XCTAssertEqual(view.findAll(ViewType.SecureField.self).count, 0)
        XCTAssertThrowsError(try view.find(button: "Save Token"))
        XCTAssertThrowsError(try view.find(button: "Choose File…"))
        XCTAssertThrowsError(try view.find(text: "Manual OAuth token"))
        XCTAssertThrowsError(try view.find(text: "Import a Claude Code credentials file"))
        // With Copilot off, the only Test Connection is Claude's.
        XCTAssertEqual(view.findAll(ViewType.Button.self, where: {
            (try? $0.labelView().text().string()) == "Test Connection"
        }).count, 1)
    }

    /// What replaces the reconnect hoops: the one instruction that works.
    func testTheClaudeHelpSaysHowAnExpiredSignInRecovers() {
        XCTAssertTrue(SettingsView.claudeConnectionHelp.contains("send Claude Code a prompt"))
    }

    @MainActor
    func testOnAppearPopulatesTheCopilotTokenFieldFromTheKeychain() throws {
        _ = CredentialsProvider.saveManualToken("tok-copilot", service: Self.keychainService,
                                                account: CopilotCredentialsProvider.manualAccount)
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(CopilotCredentialSource.manual.rawValue,
                                  forKey: SettingsKeys.copilotCredentialSource)
        let sut = settingsView()
        host(sut)
        visit(sut) { view in
            let inputs = try view.findAll(ViewType.SecureField.self).map { try $0.input() }
            XCTAssertEqual(inputs, ["tok-copilot"])
        }
    }

    @MainActor
    func testCopilotSaveTokenWritesItsOwnSlotOnly() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(CopilotCredentialSource.manual.rawValue,
                                  forKey: SettingsKeys.copilotCredentialSource)
        let notified = Box(0)
        let sut = settingsView { notified.value += 1 }
        host(sut)
        visit(sut) { view in
            try view.find(ViewType.SecureField.self).setInput("cop-fresh")
        }
        visit(sut) { view in
            try view.find(button: "Save Token").tap()
        }
        XCTAssertEqual(CredentialsProvider.readManualToken(service: Self.keychainService,
                                                           account: CopilotCredentialsProvider.manualAccount),
                       "cop-fresh")
        // The retired Claude slot shares this service and must stay empty.
        XCTAssertNil(CredentialsProvider.readManualToken(
            service: Self.keychainService, account: CredentialsProvider.legacyManualAccount))
        XCTAssertEqual(notified.value, 1)
        visit(sut) { view in
            XCTAssertNoThrow(try view.find(text: "Saved"))
        }
    }

    // MARK: - Test Connection, pressed for real (hosted, async)

    private let threeLimits = #"{"limits":[{"kind":"session","percent":24},{"kind":"weekly_all","percent":8},{"kind":"weekly_scoped","percent":19,"scope":{"model":{"display_name":"Fable"}}}]}"#

    @MainActor
    func testTestConnectionShowsTheVerdictFromARealFetch() throws {
        let body = threeLimits
        let authorization = Box<String?>(nil)
        MockURLProtocol.handler = { request in
            authorization.value = request.value(forHTTPHeaderField: "Authorization")
            return (HTTPURLResponse(url: request.url!, statusCode: 200,
                                    httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let sut = settingsView(session: mockSession(), claudeToken: { "from-claude-code" })
        host(sut)
        visit(sut) { view in
            try view.find(button: "Test Connection").tap()
        }
        XCTAssertTrue(awaitText(sut, "Connected — 3 limits reported"))
        // The button uses the view's injected loader — the seam that keeps a
        // press here from reading the real Claude Code sign-in.
        XCTAssertEqual(authorization.value, "Bearer from-claude-code")
    }

    @MainActor
    func testTestConnectionWithNoClaudeCodeSignInSaysSo() throws {
        let requests = Box(0)
        MockURLProtocol.handler = { request in
            requests.value += 1
            return (HTTPURLResponse(url: request.url!, statusCode: 200,
                                    httpVersion: nil, headerFields: nil)!, Data())
        }
        let sut = settingsView(session: mockSession(),
                               claudeToken: { throw CredentialError.notFound })
        host(sut)
        visit(sut) { view in
            try view.find(button: "Test Connection").tap()
        }
        XCTAssertTrue(awaitText(sut, CredentialError.notFound.errorDescription!))
        XCTAssertEqual(requests.value, 0)
    }

    @MainActor
    func testTestConnectionFailureSurfacesTheError() throws {
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 401,
                             httpVersion: nil, headerFields: nil)!, Data())
        }
        let sut = settingsView(session: mockSession())
        host(sut)
        visit(sut) { view in
            try view.find(button: "Test Connection").tap()
        }
        XCTAssertTrue(awaitText(
            sut, "Not authorized — your Claude Code sign-in has expired. "
                + "Send Claude Code a prompt and it will refresh itself."))
    }

    /// A stored Copilot source value this build has never heard of must act
    /// like manual-with-no-token: an inline error, and no network traffic.
    func testAnUnknownStoredCopilotSourceFallsBackToManualWithoutFetching() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set("bogus", forKey: SettingsKeys.copilotCredentialSource)
        let requests = Box(0)
        MockURLProtocol.handler = { request in
            requests.value += 1
            return (HTTPURLResponse(url: request.url!, statusCode: 500,
                                    httpVersion: nil, headerFields: nil)!, Data())
        }
        let sut = settingsView(session: mockSession())
        // The per-source controls also read the unknown value and must fall
        // back to the manual arm (a SecureField), not render nothing.
        XCTAssertEqual(try sut.inspect().findAll(ViewType.SecureField.self).count, 1)
        let buttons = try sut.inspect().findAll(ViewType.Button.self, where: {
            (try? $0.labelView().text().string()) == "Test Connection"
        })
        XCTAssertEqual(buttons.count, 2)
        try buttons.last?.tap()  // Copilot's; Claude's comes first
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(requests.value, 0)
    }

    @MainActor
    func testOnAppearNormalizesUnknownStoredValues() throws {
        UserDefaults.standard.set("bogus", forKey: SettingsKeys.copilotCredentialSource)
        UserDefaults.standard.set("bogus", forKey: SettingsKeys.menuBarLabel)
        let sut = settingsView()
        host(sut)
        visit(sut) { _ in }
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsKeys.copilotCredentialSource),
                       CopilotCredentialSource.manual.rawValue)
        XCTAssertEqual(UserDefaults.standard.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.off.rawValue)
    }

    @MainActor
    func testCopilotForgetClearsItsOwnImport() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(CopilotCredentialSource.importedFile.rawValue,
                                  forKey: SettingsKeys.copilotCredentialSource)
        let dir = TestFixtures.tempDirectory()
        tempDirs.append(dir)
        let fileURL = dir.appendingPathComponent("apps.json")
        try Data(#"{"github.com:app":{"oauth_token":"gho_x"}}"#.utf8).write(to: fileURL)
        let copilotFile = ImportedCredentialFile(defaultsKey: SettingsKeys.copilotCredentialFile,
                                                 describing: "Copilot config",
                                                 defaults: bookmarks)
        try copilotFile.store(fileURL)

        let sut = settingsView()
        host(sut)
        visit(sut) { view in
            try view.find(button: "Forget").tap()
        }
        XCTAssertFalse(copilotFile.hasImport)
    }

    @MainActor
    func testCopilotTestConnectionFailureReadsAsAFailure() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(CopilotCredentialSource.manual.rawValue,
                                  forKey: SettingsKeys.copilotCredentialSource)
        _ = CredentialsProvider.saveManualToken("gho_bad", service: Self.keychainService,
                                                account: CopilotCredentialsProvider.manualAccount)
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 401,
                             httpVersion: nil, headerFields: nil)!, Data())
        }
        let sut = settingsView(session: mockSession())
        host(sut)
        visit(sut) { view in
            let buttons = try view.findAll(ViewType.Button.self, where: {
                (try? $0.labelView().text().string()) == "Test Connection"
            })
            try buttons.last?.tap()
        }
        XCTAssertTrue(awaitText(
            sut, "GitHub token rejected — sign in to Copilot in your editor, or set a token in Settings."))
    }

    @MainActor
    func testCopilotTestConnectionShowsTheVerdict() throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.copilotEnabled)
        UserDefaults.standard.set(CopilotCredentialSource.manual.rawValue,
                                  forKey: SettingsKeys.copilotCredentialSource)
        _ = CredentialsProvider.saveManualToken("gho_test", service: Self.keychainService,
                                                account: CopilotCredentialsProvider.manualAccount)
        let body = #"{"quota_snapshots":{"premium_interactions":{"entitlement":300,"credits_used":75,"unlimited":false}}}"#
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200,
                             httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let sut = settingsView(session: mockSession())
        host(sut)
        visit(sut) { view in
            // The Claude section's Test Connection comes first; Copilot's is last.
            let buttons = try view.findAll(ViewType.Button.self, where: {
                (try? $0.labelView().text().string()) == "Test Connection"
            })
            XCTAssertEqual(buttons.count, 2)
            try buttons.last?.tap()
        }
        XCTAssertTrue(awaitText(sut, "Connected — 75 of 300 credits used"))
    }
}
