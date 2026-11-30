import AppKit
import SwiftUI
import XCTest

@testable import Tokes

/// StatusItemController against a real NSStatusItem: init wiring, the state
/// and defaults subscriptions redrawing the actual button, hover scheduling,
/// and the context menu's wiring.
///
/// The popover open path is driven with `presentPopover` stubbed, so
/// everything `showPopover` does except putting a window on screen runs.
///
/// Deliberately out of bounds, because each would raise a window or steal
/// focus from a parallel session: really showing the popover, statusButtonClicked
/// (activates the app), openSettings (orders a window front), and the
/// click monitors (need real out-of-process events).
final class StatusItemControllerLiveTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempDir: URL!
    private var state: AppState!
    private var client: MockUsageClient!
    private var poller: UsagePoller!
    private var controller: StatusItemController?

    override func setUp() {
        super.setUp()
        suiteName = "com.appideas.tokes.tests.statusitem.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        tempDir = TestFixtures.tempDirectory()
        state = AppState()
        client = MockUsageClient()
        poller = UsagePoller(state: state, history: HistoryStore(directory: tempDir),
                             client: client, credentials: MockCredentials(),
                             copilotClient: MockCopilotClient(),
                             copilotCredentials: MockCredentials(),
                             defaults: defaults)
    }

    override func tearDown() {
        if let controller { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        controller = nil
        poller.stop()
        try? FileManager.default.removeItem(at: tempDir)
        UserDefaults.standard.removeSuite(named: suiteName)
        for key in [SettingsKeys.menuBarLabel, SettingsKeys.showScopedWeekly,
                    SettingsKeys.showSession] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    /// Builds the controller, skipping when the environment has no window
    /// server to hand out a status item button (headless CI).
    private func makeController() throws -> StatusItemController {
        let c = StatusItemController(state: state, poller: poller)
        controller = c
        try XCTSkipUnless(c.statusItem.button != nil,
                          "no status item button in this environment")
        return c
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Spins the main run loop until `condition` holds, up to two seconds.
    private func settle(_ condition: () -> Bool) -> Bool {
        for _ in 0..<40 {
            if condition() { return true }
            spin(0.05)
        }
        return condition()
    }

    private func publishSnapshot() {
        state.snapshot = UsageSnapshot(limits: [
            TestFixtures.limit(id: "session", label: "Session (5 hr)", percent: 24, isSession: true),
            TestFixtures.limit(id: "weekly_all", label: "Weekly (7 day)", percent: 18),
            TestFixtures.limit(id: "weekly_scoped:Fable", label: "Weekly Fable", percent: 19),
        ], fetchedAt: Date())
    }

    // MARK: - Wiring

    func testInitWiresTheButtonActionAndTrackingArea() throws {
        let c = try makeController()
        let button = c.statusItem.button!
        XCTAssertTrue(button.target === c)
        XCTAssertEqual(button.action, NSSelectorFromString("statusButtonClicked"))
        XCTAssertTrue(button.trackingAreas.contains { $0.owner === c })
    }

    /// Regression pin for the NSObject-owner selector trap: Swift would export
    /// these as mouseEnteredWith:/mouseExitedWith: without the explicit @objc
    /// names, and the tracking area's messages would be dropped silently.
    func testHoverHandlersExportUnderTheSelectorsTheTrackingAreaSends() {
        XCTAssertTrue(StatusItemController.instancesRespond(to: NSSelectorFromString("mouseEntered:")))
        XCTAssertTrue(StatusItemController.instancesRespond(to: NSSelectorFromString("mouseExited:")))
        XCTAssertFalse(StatusItemController.instancesRespond(to: NSSelectorFromString("mouseEnteredWith:")))
    }

    // MARK: - The subscriptions redraw the real button

    func testASnapshotRedrawsTheButtonTitleAndToolTip() throws {
        UserDefaults.standard.set(MenuBarLabel.session.rawValue, forKey: SettingsKeys.menuBarLabel)
        let c = try makeController()
        let button = c.statusItem.button!
        XCTAssertEqual(button.toolTip, "Tokes — waiting for usage data")

        publishSnapshot()
        XCTAssertTrue(settle { button.toolTip?.contains("Session (5 hr): 24%") == true })
        XCTAssertTrue(button.toolTip?.hasPrefix("Claude usage — ") == true)
        XCTAssertEqual(button.attributedTitle.string, " 24%")
    }

    func testAPollErrorTurnsTheTitleOrange() throws {
        UserDefaults.standard.set(MenuBarLabel.session.rawValue, forKey: SettingsKeys.menuBarLabel)
        let c = try makeController()
        let button = c.statusItem.button!
        publishSnapshot()
        _ = settle { button.attributedTitle.string == " 24%" }
        var color = button.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, .labelColor)

        state.errorMessage = "usage API down"
        XCTAssertTrue(settle {
            (button.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor)
                == .systemOrange
        })
        color = button.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, .systemOrange)
    }

    /// Changing a default redraws without a new snapshot: the scoped weekly
    /// bucket leaves the tooltip and the icon gives up its third track.
    func testTheDefaultsSubscriptionRedrawsTheButton() throws {
        let c = try makeController()
        let button = c.statusItem.button!
        publishSnapshot()
        XCTAssertTrue(settle { button.toolTip?.contains("Weekly Fable: 19%") == true })
        let threeTrackWidth = button.image!.size.width

        UserDefaults.standard.set(false, forKey: SettingsKeys.showScopedWeekly)
        XCTAssertTrue(settle { button.toolTip?.contains("Weekly Fable") == false })
        XCTAssertLessThan(button.image!.size.width, threeTrackWidth)
    }

    // MARK: - Hover scheduling stays off-screen

    func testHoverInThenOutNeverShowsAPopover() throws {
        let c = try makeController()
        func popoverWindows() -> Int {
            NSApp.windows.filter { $0.className.contains("Popover") && $0.isVisible }.count
        }
        XCTAssertEqual(popoverWindows(), 0)
        c.mouseEntered(with: NSEvent())
        c.mouseExited(with: NSEvent())
        // Sampled continuously across both the cancelled 0.15s show and the
        // 0.4s hide: a popover that flashed open and was closed again by the
        // hide pass would slip past a single check at the end.
        let deadline = Date().addingTimeInterval(0.7)
        while Date() < deadline {
            spin(0.05)
            XCTAssertEqual(popoverWindows(), 0)
        }
    }

    // MARK: - Opening the popover never polls

    /// Replaces the on-screen presentation with a counter, so the hover path
    /// runs for real without raising a window.
    private func stubPresentation(_ c: StatusItemController) -> () -> Int {
        var presented = 0
        c.presentPopover = { _, _ in presented += 1 }
        return { presented }
    }

    /// The popover opens on a 0.15 s hover dwell, and it used to refresh stale
    /// data on the way up — so ordinary use of the menu bar was a stream of
    /// off-schedule polls that ran the usage endpoint into its 429s. The
    /// operator ruled on 2026-11-30 that only the refresh button polls off
    /// schedule. Both shapes the old code polled on are covered: nothing
    /// fetched yet, and a snapshot an hour old (what a stuck provider pins
    /// `fetchedAt` to). Each opening is confirmed to have happened, so the
    /// zero cannot come from a hover that never reached `showPopover`.
    func testOpeningThePopoverOnHoverNeverPolls() throws {
        let c = try makeController()
        let presented = stubPresentation(c)

        XCTAssertNil(state.snapshot)
        c.mouseEntered(with: NSEvent())
        XCTAssertTrue(settle { presented() == 1 }, "the hover never opened the popover")

        state.snapshot = TestFixtures.snapshot(percents: ["session": 1],
                                               fetchedAt: Date().addingTimeInterval(-3600))
        for opening in 2...4 {
            c.mouseEntered(with: NSEvent())
            XCTAssertTrue(settle { presented() == opening }, "opening \(opening) never happened")
        }
        // Long enough for a poll the openings scheduled to reach the client:
        // `refreshNow` hops through a main-actor Task, which this spin runs.
        spin(0.3)
        XCTAssertEqual(client.fetchCount, 0)
    }

    /// The other half of the ruling: the popover's refresh button is the way
    /// to ask off schedule, and it must still reach the network.
    func testThePopoverRefreshButtonPolls() throws {
        let c = try makeController()
        let hosted = try XCTUnwrap(c.popover.contentViewController as? NSHostingController<PopoverView>)
        hosted.rootView.onRefresh()
        XCTAssertTrue(settle { self.client.fetchCount == 1 })
    }

    // MARK: - Context menu

    func testTheContextMenuIsWiredToTheRealActions() throws {
        let c = try makeController()
        let menu = c.contextMenu()
        XCTAssertEqual(menu.items.map(\.title),
                       ["Refresh Now", "Settings…", "Check for Updates…", "", "Quit Tokes"])
        XCTAssertTrue(menu.items[3].isSeparatorItem)
        XCTAssertTrue(menu.items[0].target === c)
        XCTAssertTrue(menu.items[1].target === c)
        XCTAssertEqual(menu.items[1].action, NSSelectorFromString("settingsAction"))
        XCTAssertEqual(menu.items[1].keyEquivalent, ",")
        // Not performed here: the action opens Settings, which raises a window.
        XCTAssertTrue(menu.items[2].target === c)
        XCTAssertEqual(menu.items[2].action, NSSelectorFromString("checkForUpdatesAction"))
        XCTAssertTrue(c.responds(to: NSSelectorFromString("checkForUpdatesAction")))
        XCTAssertEqual(menu.items[4].action, #selector(NSApplication.terminate(_:)))
        XCTAssertEqual(menu.items[4].keyEquivalent, "q")
    }

    func testRefreshNowInTheMenuActuallyPolls() throws {
        let c = try makeController()
        let menu = c.contextMenu()
        menu.performActionForItem(at: 0)
        XCTAssertTrue(settle { self.client.fetchCount == 1 })
    }

    // MARK: - Pure geometry and click decisions

    func testPopoverFrameSitsCenteredUnderTheStatusItem() {
        let frame = StatusItemController.popoverFrame(
            current: NSRect(x: 0, y: 0, width: 300, height: 400),
            buttonWindowFrame: NSRect(x: 850, y: 975, width: 30, height: 25),
            screenFrame: NSRect(x: 0, y: 0, width: 1800, height: 1000),
            visibleFrame: NSRect(x: 0, y: 0, width: 1800, height: 975))
        XCTAssertEqual(frame.origin.x, 850 + 15 - 150)
        XCTAssertEqual(frame.origin.y, 975 - 400)
    }

    func testPopoverFrameClampsToTheLeftScreenEdge() {
        let frame = StatusItemController.popoverFrame(
            current: NSRect(x: 0, y: 0, width: 300, height: 400),
            buttonWindowFrame: NSRect(x: 10, y: 975, width: 30, height: 25),
            screenFrame: NSRect(x: 0, y: 0, width: 1800, height: 1000),
            visibleFrame: NSRect(x: 0, y: 0, width: 1800, height: 975))
        XCTAssertEqual(frame.origin.x, 8)
    }

    func testPopoverFrameClampsToTheRightScreenEdge() {
        let frame = StatusItemController.popoverFrame(
            current: NSRect(x: 0, y: 0, width: 300, height: 400),
            buttonWindowFrame: NSRect(x: 1770, y: 975, width: 30, height: 25),
            screenFrame: NSRect(x: 0, y: 0, width: 1800, height: 1000),
            visibleFrame: NSRect(x: 0, y: 0, width: 1800, height: 975))
        XCTAssertEqual(frame.origin.x, 1800 - 300 - 8)
    }

    // MARK: Settings window placement

    /// Two side-by-side displays, the secondary to the right and offset
    /// vertically, the way a multi-monitor arrangement usually looks.
    private let mainScreen = NSRect(x: 0, y: 0, width: 1800, height: 1000)
    private let sideScreen = NSRect(x: 1800, y: -200, width: 2560, height: 1440)
    private let settingsSize = NSSize(width: 460, height: 588)

    func testSettingsOpensCenteredUnderTheMouse() {
        let visible = NSRect(x: 1800, y: -200, width: 2560, height: 1415)
        let frame = StatusItemController.settingsFrame(
            size: settingsSize, mouse: NSPoint(x: 3000, y: 900), visibleFrame: visible)
        XCTAssertEqual(frame.origin.x, 3000 - 230)
        XCTAssertEqual(frame.maxY, 900)
        XCTAssertEqual(frame.size, settingsSize)
    }

    func testSettingsOpenedFromTheMenuBarSitsBelowIt() {
        // The pointer is on the menu bar; the window must not overlap it.
        let visible = NSRect(x: 0, y: 0, width: 1800, height: 975)
        let frame = StatusItemController.settingsFrame(
            size: settingsSize, mouse: NSPoint(x: 900, y: 990), visibleFrame: visible)
        XCTAssertEqual(frame.maxY, 975)
        XCTAssertEqual(frame.midX, 900)
    }

    func testSettingsClampsIntoTheVisibleFrame() {
        let visible = NSRect(x: 1800, y: -130, width: 2560, height: 1345)
        // Bottom-left corner of the side display: pushed right and up.
        let low = StatusItemController.settingsFrame(
            size: settingsSize, mouse: NSPoint(x: 1810, y: -150), visibleFrame: visible)
        XCTAssertEqual(low.minX, 1800)
        XCTAssertEqual(low.minY, -130)
        // Right edge: pulled left so it doesn't spill onto nothing.
        let right = StatusItemController.settingsFrame(
            size: settingsSize, mouse: NSPoint(x: 4350, y: 600), visibleFrame: visible)
        XCTAssertEqual(right.maxX, 4360)
    }

    func testSettingsTallerThanTheScreenKeepsItsTitleBarVisible() {
        let visible = NSRect(x: 0, y: 0, width: 1024, height: 500)
        let frame = StatusItemController.settingsFrame(
            size: NSSize(width: 1200, height: 700), mouse: NSPoint(x: 500, y: 100),
            visibleFrame: visible)
        XCTAssertEqual(frame.maxY, 500)
        XCTAssertEqual(frame.minX, 0)
    }

    func testScreenContainingThePointer() {
        let frames = [mainScreen, sideScreen]
        XCTAssertEqual(StatusItemController.screen(containing: NSPoint(x: 100, y: 100), among: frames), 0)
        XCTAssertEqual(StatusItemController.screen(containing: NSPoint(x: 2500, y: -100), among: frames), 1)
        // The very top row of the side display (its menu bar) still counts.
        XCTAssertEqual(StatusItemController.screen(containing: NSPoint(x: 2500, y: 1240), among: frames), 1)
        XCTAssertNil(StatusItemController.screen(containing: NSPoint(x: 100, y: 1100), among: frames))
    }

    func testOutsideClickDecision() {
        // Never shown; isReleasedWhenClosed defaults to true, so closing (or
        // ARC releasing a closed one) would over-release and crash.
        let a = NSWindow(), b = NSWindow(), other = NSWindow()
        for w in [a, b, other] { w.isReleasedWhenClosed = false }
        XCTAssertFalse(StatusItemController.isOutsideClick(eventWindow: a, popoverWindow: a, statusWindow: b))
        XCTAssertFalse(StatusItemController.isOutsideClick(eventWindow: b, popoverWindow: a, statusWindow: b))
        XCTAssertTrue(StatusItemController.isOutsideClick(eventWindow: other, popoverWindow: a, statusWindow: b))
        // The global monitor's case: clicks in other apps carry no window.
        XCTAssertTrue(StatusItemController.isOutsideClick(eventWindow: nil, popoverWindow: a, statusWindow: b))
    }
}
