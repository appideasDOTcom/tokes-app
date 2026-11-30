import Foundation
import XCTest

@testable import Tokes

/// Scripted UpdateChecking stand-in: returns queued results and counts calls.
final class MockUpdateChecker: UpdateChecking {
    var results: [Result<ReleaseInfo, Error>] = []
    private(set) var calls = 0

    func latestRelease() async throws -> ReleaseInfo {
        calls += 1
        guard !results.isEmpty else { throw UpdateError.http(599) }
        return try results.removeFirst().get()
    }
}

/// Scripted UpdateInstalling stand-in: records what it was asked to install.
final class MockUpdateInstaller: UpdateInstalling {
    var result: Result<URL, Error> = .success(URL(fileURLWithPath: "/Applications/Tokes.app"))
    private(set) var installs: [(release: ReleaseInfo, current: AppVersion)] = []

    func install(_ release: ReleaseInfo, replacing current: AppVersion) async throws -> URL {
        installs.append((release, current))
        return try result.get()
    }
}

/// A model wired entirely to stand-ins: no network, no installer, and — the
/// two that matter most in a test process — no relaunch and no terminate.
@MainActor
struct UpdateHarness {
    let model = UpdateModel()
    let checker = MockUpdateChecker()
    let installer = MockUpdateInstaller()
    let suiteName = "com.appideas.tokes.tests.updates.\(UUID().uuidString)"
    let defaults: UserDefaults
    /// Ordered record of the side effects an install ends with.
    final class Log { var events: [String] = []; var clock = utcDate(2026, 11, 30, 12) }
    let log = Log()

    init(current: String? = "1.6.1") {
        defaults = UserDefaults(suiteName: suiteName)!
        model.checker = checker
        model.installer = installer
        model.defaults = defaults
        model.currentVersion = current.flatMap(AppVersion.init)
        let log = log
        model.now = { log.clock }
        model.relaunch = { log.events.append("relaunch \($0.path)") }
        model.terminate = { log.events.append("terminate") }
    }

    func tearDown() {
        model.stopAutomaticChecks()
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    static func release(_ version: String) -> ReleaseInfo {
        ReleaseInfo(
            version: AppVersion(version)!,
            downloadURL: URL(string: "https://github.com/appideasDOTcom/tokes-app/releases/download/v\(version)/Tokes-\(version).zip")!,
            size: 10, sha256: nil,
            pageURL: URL(string: "https://github.com/appideasDOTcom/tokes-app/releases/tag/v\(version)")!)
    }
}

@MainActor
final class UpdateModelTests: XCTestCase {
    private var h: UpdateHarness!

    override func setUp() async throws {
        h = UpdateHarness()
    }

    override func tearDown() async throws {
        h.tearDown()
        h = nil
    }

    private func lastCheck() -> Double { h.defaults.double(forKey: SettingsKeys.lastUpdateCheck) }
    private func lastAttempt() -> Double { h.defaults.double(forKey: SettingsKeys.lastUpdateCheckAttempt) }

    // MARK: - Manual check

    func testANewerReleaseBecomesAvailable() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.model.checkNow()
        XCTAssertEqual(h.model.phase, .checking)
        await h.model.settle()

        XCTAssertEqual(h.model.phase, .available)
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))
        XCTAssertEqual(lastCheck(), h.log.clock.timeIntervalSince1970)
        XCTAssertEqual(lastAttempt(), h.log.clock.timeIntervalSince1970)
    }

    /// The same version, and an older "latest", are both "up to date": the
    /// app must never offer to install what it already is, or a downgrade.
    func testTheSameOrAnOlderReleaseIsUpToDate() async {
        for version in ["1.6.1", "1.6.0", "1.6", "0.9.9"] {
            h.checker.results = [.success(UpdateHarness.release(version))]
            h.model.checkNow()
            await h.model.settle()
            XCTAssertEqual(h.model.phase, .upToDate, version)
            XCTAssertNil(h.model.available, version)
        }
    }

    func testAManualCheckReportsItsFailure() async {
        h.checker.results = [.failure(UpdateError.rateLimited)]
        h.model.checkNow()
        await h.model.settle()

        XCTAssertEqual(h.model.phase, .failed(UpdateError.rateLimited.localizedDescription))
        XCTAssertNil(h.model.available)
        // The attempt is recorded; an answer is not.
        XCTAssertEqual(lastAttempt(), h.log.clock.timeIntervalSince1970)
        XCTAssertEqual(lastCheck(), 0)
    }

    func testAFailedRecheckKeepsTheUpdateAlreadyFound() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2")), .failure(UpdateError.http(500))]
        h.model.checkNow()
        await h.model.settle()
        h.model.checkNow()
        await h.model.settle()

        XCTAssertEqual(h.model.phase, .failed(UpdateError.http(500).localizedDescription))
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))
    }

    func testALaterCheckThatFindsNothingWithdrawsTheOffer() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2")),
                             .success(UpdateHarness.release("1.6.1"))]
        h.model.checkNow()
        await h.model.settle()
        h.model.checkNow()
        await h.model.settle()
        XCTAssertNil(h.model.available)
        XCTAssertEqual(h.model.phase, .upToDate)
    }

    func testASecondPressWhileCheckingDoesNotAskTwice() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2")),
                             .success(UpdateHarness.release("1.6.2"))]
        h.model.checkNow()
        h.model.checkNow()
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
    }

    func testAnUnversionedCopyIsNeverOfferedAnUpdate() async {
        h.tearDown()
        h = UpdateHarness(current: nil)
        h.checker.results = [.success(UpdateHarness.release("9.0.0"))]
        h.model.checkNow()
        await h.model.settle()
        XCTAssertNil(h.model.available)
        XCTAssertEqual(h.model.phase, .upToDate)
        XCTAssertFalse(UpdateModel.isNewer(AppVersion("9.0.0")!, than: nil))
        XCTAssertTrue(UpdateModel.isNewer(AppVersion("1.6.2")!, than: AppVersion("1.6.1")))
        XCTAssertFalse(UpdateModel.isNewer(AppVersion("1.6.1")!, than: AppVersion("1.6.1")))
    }

    // MARK: - Automatic check

    func testDueRules() {
        let now = utcDate(2026, 11, 30, 12)
        func due(enabled: Bool = true, first: Bool = false, success: TimeInterval? = nil,
                 attempt: TimeInterval? = nil) -> Bool {
            UpdateModel.isDue(enabled: enabled, firstThisLaunch: first,
                              lastSuccess: success.map { now.addingTimeInterval(-$0) },
                              lastAttempt: attempt.map { now.addingTimeInterval(-$0) }, now: now)
        }
        let hour: TimeInterval = 3600, day: TimeInterval = 86400

        // Off means off, whatever else is true.
        XCTAssertFalse(due(enabled: false, first: true))
        XCTAssertFalse(due(enabled: false, success: 10 * day, attempt: 10 * day))

        // Never checked: due.
        XCTAssertTrue(due())
        // Daily after the last answer.
        XCTAssertFalse(due(success: day - 1, attempt: day - 1))
        XCTAssertTrue(due(success: day, attempt: day))
        // Once per launch, even inside the day...
        XCTAssertTrue(due(first: true, success: 2 * hour, attempt: 2 * hour))
        // ...but never within an hour of the last attempt, launch or not —
        // this is what stops a relaunch loop or an offline Mac from hammering.
        XCTAssertFalse(due(first: true, success: hour - 1, attempt: hour - 1))
        XCTAssertFalse(due(success: 5 * day, attempt: hour - 1))
        XCTAssertTrue(due(success: 5 * day, attempt: hour))
        // A failing check (old success, recent attempt) retries hourly.
        XCTAssertFalse(due(success: nil, attempt: 60))
        XCTAssertTrue(due(success: nil, attempt: hour + 1))

        // Timestamps in the future — the clock was set back — never park it.
        XCTAssertTrue(due(success: -5 * day, attempt: -5 * day))
        XCTAssertTrue(due(success: day * 2, attempt: -60))
    }

    func testTheSettingDefaultsToOnAndIsReadFromDefaults() {
        XCTAssertTrue(UpdateModel.automaticChecksEnabled(in: h.defaults))
        h.defaults.set(false, forKey: SettingsKeys.automaticUpdateChecks)
        XCTAssertFalse(UpdateModel.automaticChecksEnabled(in: h.defaults))
    }

    func testAnAutomaticCheckRunsWhenDueAndFindsTheUpdate() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))
        XCTAssertEqual(h.model.phase, .available)
    }

    func testAutomaticChecksMakeNoRequestWhenTurnedOff() async {
        h.defaults.set(false, forKey: SettingsKeys.automaticUpdateChecks)
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.model.checkIfDue()
        h.model.startAutomaticChecks()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 0)
        XCTAssertEqual(h.model.phase, .idle)
        XCTAssertEqual(lastAttempt(), 0)
    }

    /// An automatic check that fails must not put an error in Settings: the
    /// user did not ask, and an offline Mac is not a problem to report.
    func testAnAutomaticFailureIsSilentAndRetriesAfterTheFloor() async {
        h.checker.results = [.failure(UpdateError.network("offline")),
                             .failure(UpdateError.network("offline")),
                             .success(UpdateHarness.release("1.6.2"))]
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.model.phase, .idle)
        XCTAssertEqual(h.checker.calls, 1)

        // Inside the floor: nothing, however often the timer asks.
        h.log.clock += UpdateModel.retryFloor - 1
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)

        // Past it: asked again, fails silently again.
        h.log.clock += 1
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 2)
        XCTAssertEqual(h.model.phase, .idle)

        h.log.clock += UpdateModel.retryFloor
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 3)
        XCTAssertEqual(h.model.phase, .available)
    }

    func testASilentFailureLeavesAnEarlierResultShowing() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.2")),
                             .failure(UpdateError.network("offline"))]
        h.model.checkNow()
        await h.model.settle()
        h.log.clock += UpdateModel.checkInterval
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 2)
        XCTAssertEqual(h.model.phase, .available)
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))
    }

    func testAfterAnAnswerTheNextAutomaticCheckIsADayLater() async {
        h.checker.results = [.success(UpdateHarness.release("1.6.1")),
                             .success(UpdateHarness.release("1.6.2"))]
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.model.phase, .upToDate)

        h.log.clock += UpdateModel.checkInterval - 1
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)

        h.log.clock += 1
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 2)
        XCTAssertEqual(h.model.phase, .available)
    }

    /// A relaunch inside the day still checks once, so an update found
    /// yesterday is offered again instead of vanishing until tomorrow — but
    /// not within the hourly floor.
    func testAFreshLaunchChecksOnceEvenInsideTheDay() async {
        let now = h.log.clock.timeIntervalSince1970
        h.defaults.set(now - 2 * 3600, forKey: SettingsKeys.lastUpdateCheck)
        h.defaults.set(now - 2 * 3600, forKey: SettingsKeys.lastUpdateCheckAttempt)
        h.checker.results = [.success(UpdateHarness.release("1.6.2")),
                             .success(UpdateHarness.release("1.6.2"))]
        h.model.startAutomaticChecks()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))

        // The launch check is spent: later ticks wait for the day.
        h.log.clock += UpdateModel.retryFloor
        h.model.checkIfDue()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 1)
    }

    func testALaunchWithinTheFloorOfTheLastAttemptDoesNotCheck() async {
        let now = h.log.clock.timeIntervalSince1970
        h.defaults.set(now - 600, forKey: SettingsKeys.lastUpdateCheckAttempt)
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.model.startAutomaticChecks()
        await h.model.settle()
        XCTAssertEqual(h.checker.calls, 0)
    }

    // MARK: - Install

    private func findUpdate(_ version: String = "1.6.2") async {
        h.checker.results = [.success(UpdateHarness.release(version))]
        h.model.checkNow()
        await h.model.settle()
    }

    func testInstallHandsTheReleaseToTheInstallerThenRelaunchesThenQuits() async {
        await findUpdate()
        h.installer.result = .success(URL(fileURLWithPath: "/Applications/Tokes.app"))
        h.model.installAndRelaunch()
        XCTAssertEqual(h.model.phase, .installing)
        await h.model.settle()

        XCTAssertEqual(h.installer.installs.count, 1)
        XCTAssertEqual(h.installer.installs.first?.release, UpdateHarness.release("1.6.2"))
        XCTAssertEqual(h.installer.installs.first?.current, AppVersion("1.6.1"))
        // Order is the contract: the relauncher must be watching before this
        // process starts to exit.
        XCTAssertEqual(h.log.events, ["relaunch /Applications/Tokes.app", "terminate"])
        XCTAssertEqual(h.model.phase, .relaunching)
    }

    /// A check finding an update is never, by itself, an install — manual or
    /// automatic. Only `installAndRelaunch` reaches the installer.
    func testNothingIsInstalledWithoutBeingAsked() async {
        await findUpdate()
        h.checker.results = [.success(UpdateHarness.release("1.6.2"))]
        h.log.clock += UpdateModel.checkInterval
        h.model.checkIfDue()
        await h.model.settle()

        XCTAssertEqual(h.model.phase, .available)
        XCTAssertTrue(h.installer.installs.isEmpty)
        XCTAssertTrue(h.log.events.isEmpty)
    }

    func testInstallDoesNothingWithoutAnAvailableUpdate() async {
        h.model.installAndRelaunch()
        await h.model.settle()
        XCTAssertTrue(h.installer.installs.isEmpty)
        XCTAssertEqual(h.model.phase, .idle)
    }

    func testAFailedInstallReportsWhyAndNeitherRelaunchesNorQuits() async {
        await findUpdate()
        h.installer.result = .failure(UpdateError.signature("not signed at all"))
        h.model.installAndRelaunch()
        await h.model.settle()

        XCTAssertEqual(h.model.phase,
                       .failed(UpdateError.signature("not signed at all").localizedDescription))
        XCTAssertTrue(h.log.events.isEmpty)
        // The offer stands, so the user can try again.
        XCTAssertEqual(h.model.available, UpdateHarness.release("1.6.2"))
        XCTAssertTrue(UpdateModel.offersInstall(phase: h.model.phase, available: h.model.available))
    }

    func testIfTheRelauncherCannotStartTheAppStaysUpAndSaysWhatHappened() async {
        await findUpdate()
        let log = h.log
        h.model.relaunch = { _ in throw CocoaError(.fileNoSuchFile) }
        h.model.terminate = { log.events.append("terminate") }
        h.model.installAndRelaunch()
        await h.model.settle()

        XCTAssertTrue(h.log.events.isEmpty, "quit without anything to bring the app back")
        guard case .failed(let message) = h.model.phase else {
            return XCTFail("expected a failure, got \(h.model.phase)")
        }
        XCTAssertTrue(message.contains("1.6.2 is installed"))
        XCTAssertNil(h.model.available)
    }

    func testASecondPressWhileInstallingDoesNotInstallTwice() async {
        await findUpdate()
        h.model.installAndRelaunch()
        h.model.installAndRelaunch()
        h.model.checkNow()
        await h.model.settle()
        XCTAssertEqual(h.installer.installs.count, 1)
        XCTAssertEqual(h.checker.calls, 1)
    }

    // MARK: - What the UI says

    func testStatusLines() {
        let release = UpdateHarness.release("1.6.2")
        func line(_ phase: UpdateModel.Phase, _ available: ReleaseInfo? = nil) -> String? {
            UpdateModel.statusLine(phase: phase, available: available)?.text
        }
        XCTAssertNil(line(.idle))
        XCTAssertEqual(line(.idle, release), "Tokes 1.6.2 is available.")
        XCTAssertEqual(line(.checking), "Checking for updates…")
        XCTAssertEqual(line(.upToDate), "Tokes is up to date.")
        XCTAssertEqual(line(.available, release), "Tokes 1.6.2 is available.")
        XCTAssertEqual(line(.installing, release), "Downloading and installing Tokes 1.6.2…")
        XCTAssertEqual(line(.relaunching, release), "Restarting Tokes…")
        XCTAssertEqual(line(.failed("boom"), release), "boom")

        XCTAssertEqual(UpdateModel.statusLine(phase: .failed("boom"), available: nil)?.isError, true)
        for phase in [UpdateModel.Phase.checking, .upToDate, .available, .installing, .relaunching] {
            XCTAssertEqual(UpdateModel.statusLine(phase: phase, available: release)?.isError, false)
        }
    }

    func testInstallIsOfferedOnlyWithAReleaseAndNothingInFlight() {
        let release = UpdateHarness.release("1.6.2")
        for phase in [UpdateModel.Phase.idle, .upToDate, .available, .failed("x")] {
            XCTAssertTrue(UpdateModel.offersInstall(phase: phase, available: release), "\(phase)")
            XCTAssertFalse(UpdateModel.offersInstall(phase: phase, available: nil), "\(phase)")
            XCTAssertFalse(UpdateModel.isBusy(phase), "\(phase)")
        }
        for phase in [UpdateModel.Phase.checking, .installing, .relaunching] {
            XCTAssertFalse(UpdateModel.offersInstall(phase: phase, available: release), "\(phase)")
            XCTAssertTrue(UpdateModel.isBusy(phase), "\(phase)")
        }
    }

    func testBannerText() {
        XCTAssertNil(UpdateModel.bannerText(available: nil))
        XCTAssertEqual(UpdateModel.bannerText(available: UpdateHarness.release("1.6.2")),
                       "Tokes 1.6.2 is available")
    }

    /// Every failure a user can meet says, in words, that nothing was
    /// installed or that their copy is unchanged — the one thing they need to
    /// know after pressing a button that replaces the app.
    func testInstallFailuresSayTheCurrentCopyIsSafe() {
        let failures: [UpdateError] = [
            .corrupt("x"), .unpack("x"), .signature("x"),
            .wrongVersion(expected: "1.6.2", found: "1.6.0"), .notNewer("1.6.0"),
        ]
        for failure in failures {
            XCTAssertTrue(failure.localizedDescription.contains("Nothing was installed"), "\(failure)")
        }
        XCTAssertTrue(UpdateError.install("x").localizedDescription.contains("unchanged"))
        XCTAssertTrue(UpdateError.signature("x").localizedDescription.contains("notarized by Apple"))
    }
}
