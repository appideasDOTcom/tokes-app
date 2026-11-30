import AppKit
import SwiftUI
import ViewInspector
import XCTest

@testable import Tokes

/// First-run detection: decided from the persistent domain by name, because
/// the registration domain is process-global — `registerDefaults` anywhere in
/// this process makes every key read as set through `object(forKey:)`.
final class FirstRunTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "TokesTests-firstrun-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testAFreshInstallIsAFirstRun() {
        XCTAssertTrue(AppDelegate.isFirstRun(domainName: suiteName))
    }

    func testTheMarkerEndsFirstRunForGood() {
        defaults.set(true, forKey: SettingsKeys.didCompleteFirstRun)
        XCTAssertFalse(AppDelegate.isFirstRun(domainName: suiteName))
    }

    /// An upgrade install predates the marker key entirely — any persisted
    /// configuration is the evidence that keeps Settings from popping open
    /// once after the update.
    func testAnyPersistedConfigurationCountsAsAPriorRun() {
        let evidence: [(String, Any)] = [
            (SettingsKeys.legacyCredentialSource, "manual"),
            (SettingsKeys.copilotEnabled, true),
            (SettingsKeys.menuBarLabel, MenuBarLabel.session.rawValue),
            (SettingsKeys.legacyShowLabel, false),
            (SettingsKeys.legacyClaudeCredentialFile, Data([1, 2, 3])),
            (SettingsKeys.copilotCredentialFile, Data([4, 5, 6])),
        ]
        for (key, value) in evidence {
            defaults.set(value, forKey: key)
            XCTAssertFalse(AppDelegate.isFirstRun(domainName: suiteName), key)
            defaults.removeObject(forKey: key)
        }
        XCTAssertTrue(AppDelegate.isFirstRun(domainName: suiteName), "evidence fully removed")
    }

    /// The trap the persistent-domain read exists for: registration is
    /// volatile and process-global, so factory defaults must never read as
    /// user configuration.
    func testRegisteredFactoryDefaultsDoNotCountAsConfiguration() {
        AppDelegate.registerDefaults(in: defaults)
        XCTAssertTrue(AppDelegate.isFirstRun(domainName: suiteName))
    }
}

/// The popover's first-run affordance: with nothing polled and an error, the
/// way into Settings is a labeled button, not just the gear icon.
@MainActor
final class PopoverOnboardingTests: XCTestCase {
    private final class Counter {
        var count = 0
    }

    private func popover(state: AppState, onSettings: @escaping () -> Void = {}) -> PopoverView {
        PopoverView(state: state, onHoverChanged: { _ in }, onSettings: onSettings,
                    onRefresh: {}, onQuit: {})
    }

    /// The presence case is asserted on the rendered view. This is also the
    /// only state ViewInspector can traverse: a snapshot brings `UsageChart`,
    /// whose Charts-framework internals SIGTRAP when a `find` evaluates their
    /// GeometryReader outside a live rendering context.
    func testASetupErrorWithNothingPolledOffersSettings() throws {
        let state = AppState()
        state.errorMessage = CredentialError.notFound.errorDescription
        let counter = Counter()
        let view = popover(state: state, onSettings: { counter.count += 1 })

        let button = try view.inspect().find(button: "Open Settings…")
        try button.tap()
        XCTAssertEqual(counter.count, 1)
    }

    /// The absence cases are pinned on the view's own decision function —
    /// inspecting a snapshot-bearing popover crashes in Charts (see above),
    /// and the condition is exactly what these cases are about: once data has
    /// flowed, an error is a hiccup, not a setup problem.
    func testAnErrorAfterDataFlowsKeepsTheCompactBanner() {
        let snapshot = UsageSnapshot(limits: [
            TestFixtures.limit(id: "session", label: "Session (5 hr)", percent: 24,
                               resetsAt: Date().addingTimeInterval(3600), isSession: true)
        ], fetchedAt: Date())

        XCTAssertFalse(PopoverView.offersSettingsShortcut(snapshot: snapshot,
                                                          error: "Usage API rate-limited"))
        XCTAssertFalse(PopoverView.offersSettingsShortcut(snapshot: snapshot, error: nil))
        XCTAssertFalse(PopoverView.offersSettingsShortcut(snapshot: nil, error: nil))
        XCTAssertTrue(PopoverView.offersSettingsShortcut(snapshot: nil, error: "no credentials"))
    }
}
