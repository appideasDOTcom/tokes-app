import SwiftUI
import ViewInspector
import XCTest

@testable import Tokes

/// The Settings "Updates" section and the popover's update banner, driven
/// through their real controls. Unhosted: the section's state lives in the
/// injected `UpdateModel` and in `@AppStorage`, so each `inspect()` reads the
/// truth without a window.
@MainActor
final class UpdateViewTests: XCTestCase {
    private var h: UpdateHarness!

    override func setUp() async throws {
        h = UpdateHarness()
    }

    override func tearDown() async throws {
        h.tearDown()
        h = nil
        UserDefaults.standard.removeObject(forKey: SettingsKeys.automaticUpdateChecks)
    }

    private func section() -> UpdateSection { UpdateSection(model: h.model) }

    private func texts(_ view: UpdateSection) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
    }

    // MARK: - Settings section

    func testShowsTheRunningVersionAndNothingElseUntilAsked() throws {
        let view = section()
        XCTAssertNoThrow(try view.inspect().find(text: "Tokes 1.6.1"))
        XCTAssertNoThrow(try view.inspect().find(button: "Check for Updates"))
        XCTAssertThrowsError(try view.inspect().find(button: "Install and Relaunch"))
        XCTAssertFalse(try texts(view).contains { $0.contains("up to date") || $0.contains("available") })
    }

    func testVersionLabel() {
        XCTAssertEqual(UpdateSection.versionLabel(AppVersion("1.6.1")), "Tokes 1.6.1")
        XCTAssertEqual(UpdateSection.versionLabel(nil), "Tokes (development build)")
    }

    func testPressingCheckForUpdatesAsksAndReportsUpToDate() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.1"))]
        let view = section()
        try view.inspect().find(button: "Check for Updates").tap()

        // In flight: the button is disabled so a second press cannot stack.
        XCTAssertNoThrow(try view.inspect().find(text: "Checking for updates…"))
        XCTAssertTrue(try view.inspect().find(button: "Check for Updates").isDisabled())

        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
        XCTAssertNoThrow(try view.inspect().find(text: "Tokes is up to date."))
        XCTAssertFalse(try view.inspect().find(button: "Check for Updates").isDisabled())
        XCTAssertThrowsError(try view.inspect().find(button: "Install and Relaunch"))
    }

    func testAnAvailableUpdateOffersInstallAndALinkToTheRelease() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        let view = section()
        try view.inspect().find(button: "Check for Updates").tap()
        await h.model.settle()

        XCTAssertNoThrow(try view.inspect().find(text: "Tokes 1.6.2 is available."))
        XCTAssertNoThrow(try view.inspect().find(button: "Install and Relaunch"))
        let link = try view.inspect().find(ViewType.Link.self)
        XCTAssertEqual(try link.url().absoluteString,
                       "https://github.com/appideasDOTcom/tokes-app/releases/tag/v1.6.2")
    }

    func testPressingInstallAndRelaunchInstallsRelaunchesAndQuits() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        let view = section()
        try view.inspect().find(button: "Check for Updates").tap()
        await h.model.settle()

        try view.inspect().find(button: "Install and Relaunch").tap()
        // In flight: progress is shown and neither button can be pressed again.
        XCTAssertNoThrow(try view.inspect().find(text: "Downloading and installing Tokes 1.6.2…"))
        XCTAssertThrowsError(try view.inspect().find(button: "Install and Relaunch"))
        XCTAssertTrue(try view.inspect().find(button: "Check for Updates").isDisabled())

        await h.model.settle()
        XCTAssertEqual(h.installer.installs.map(\.release), [UpdateHarness.release("1.6.2")])
        XCTAssertEqual(h.log.events, ["relaunch /Applications/Tokes.app", "terminate"])
    }

    func testAFailedInstallShowsWhyAndStillOffersTheInstall() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.installer.result = .failure(UpdateError.signature("tampered"))
        let view = section()
        try view.inspect().find(button: "Check for Updates").tap()
        await h.model.settle()
        try view.inspect().find(button: "Install and Relaunch").tap()
        await h.model.settle()

        XCTAssertNoThrow(try view.inspect().find(
            text: UpdateError.signature("tampered").localizedDescription))
        XCTAssertNoThrow(try view.inspect().find(button: "Install and Relaunch"))
        XCTAssertTrue(h.log.events.isEmpty)
    }

    func testAFailedCheckShowsTheReason() async throws {
        h.checker.results = [.failure(UpdateError.rateLimited)]
        let view = section()
        try view.inspect().find(button: "Check for Updates").tap()
        await h.model.settle()
        XCTAssertNoThrow(try view.inspect().find(text: UpdateError.rateLimited.localizedDescription))
    }

    private func automaticToggle(_ view: UpdateSection) throws -> InspectableView<ViewType.Toggle> {
        try view.inspect().find(ViewType.Toggle.self, where: {
            try $0.labelView().text().string() == "Check for updates automatically"
        })
    }

    func testTheAutomaticToggleWritesTheSettingTheModelReads() throws {
        UserDefaults.standard.removeObject(forKey: SettingsKeys.automaticUpdateChecks)
        let view = section()
        // Never set: shown on, matching what the model does with no value.
        XCTAssertTrue(try automaticToggle(view).isOn())
        XCTAssertTrue(UpdateModel.automaticChecksEnabled(in: .standard))

        try automaticToggle(view).tap()
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsKeys.automaticUpdateChecks) as? Bool,
                       false)
        XCTAssertFalse(UpdateModel.automaticChecksEnabled(in: .standard))
    }

    /// Turning automatic checks on asks straight away (when one is due)
    /// rather than waiting up to an hour for the timer; turning them off asks
    /// nothing.
    func testTurningAutomaticChecksOnChecksIfDue() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        let view = section()
        try automaticToggle(view).callOnChange(oldValue: true, newValue: false)
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 0)

        try automaticToggle(view).callOnChange(oldValue: false, newValue: true)
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
        XCTAssertNoThrow(try view.inspect().find(text: "Tokes 1.6.2 is available."))
    }

    // MARK: - Settings hosts the section with the app's model

    func testSettingsCarriesTheUpdatesSectionWiredToTheModelItWasGiven() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        let settings = SettingsView(onCredentialsChanged: {},
                                    updates: h.model,
                                    keychainService: "com.appideas.tokes.tests",
                                    bookmarkDefaults: h.defaults,
                                    testSession: mockSession(),
                                    loadClaudeToken: { "tok" })
        try settings.inspect().find(button: "Check for Updates").tap()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
        XCTAssertNoThrow(try settings.inspect().find(button: "Install and Relaunch"))
    }

    /// Updates is the form's first section. At the bottom of the fixed-height,
    /// scrolling form its Install button was below the fold, so the popover's
    /// "Update…" button opened a window with nothing to press in view.
    func testUpdatesIsTheFirstSectionInSettings() throws {
        let settings = SettingsView(onCredentialsChanged: {},
                                    updates: h.model,
                                    keychainService: "com.appideas.tokes.tests",
                                    bookmarkDefaults: h.defaults,
                                    loadClaudeToken: { "tok" })
        XCTAssertNoThrow(try settings.inspect().form().view(UpdateSection.self, 0))
        XCTAssertThrowsError(try settings.inspect().form().view(UpdateSection.self, 1))
    }

    // MARK: - Popover banner

    private func popover(onSettings: @escaping () -> Void = {}) -> PopoverView {
        // No snapshot: a snapshot brings UsageChart, which cannot be inspected.
        PopoverView(state: AppState(), updates: h.model, onHoverChanged: { _ in },
                    onSettings: onSettings, onRefresh: {}, onQuit: {})
    }

    func testThePopoverAnnouncesAnAvailableUpdateAndItsButtonOpensSettings() async throws {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.model.checkIfDue()
        await h.model.settle()

        var opened = 0
        let view = popover(onSettings: { opened += 1 })
        XCTAssertNoThrow(try view.inspect().find(text: "Tokes 1.6.2 is available"))
        try view.inspect().find(button: "Update…").tap()
        XCTAssertEqual(opened, 1)
        // The banner is a door, not a trigger: nothing installs from here.
        XCTAssertTrue(h.installer.installs.isEmpty)
    }

    func testThePopoverSaysNothingAboutUpdatesWhenThereIsNone() async throws {
        let quiet = popover()
        XCTAssertThrowsError(try quiet.inspect().find(button: "Update…"))

        h.checker.results = [.success(UpdateHarness.release("1.6.1"))]
        h.model.checkNow()
        await h.model.settle()
        XCTAssertThrowsError(try popover().inspect().find(button: "Update…"))
    }
}
