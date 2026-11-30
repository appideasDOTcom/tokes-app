import AppKit
import Foundation

/// Drives software update: the Settings "Check for Updates" button, the daily
/// automatic check, and "Install and Relaunch". Lives outside the views so the
/// whole state machine is testable without rendering anything.
///
/// Nothing is ever installed without a click. A check — manual or automatic —
/// only ever sets `available`; `installAndRelaunch()` is the one path to the
/// installer, and only a button calls it.
@MainActor
final class UpdateModel: ObservableObject {
    enum Phase: Equatable {
        /// Nothing has been asked yet this launch.
        case idle
        case checking
        /// The last check found nothing newer.
        case upToDate
        /// `available` holds a release newer than this copy.
        case available
        /// Downloading, verifying and swapping `available` in.
        case installing
        /// The new copy is in place and this one is about to exit.
        case relaunching
        /// A check the user asked for, or an install, failed; the message is
        /// what they read.
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    /// The newest release, when it is newer than this copy. Survives a failed
    /// install and a failed re-check, so the offer does not vanish on an error.
    @Published private(set) var available: ReleaseInfo?

    var checker: UpdateChecking = GitHubReleaseClient()
    var installer: UpdateInstalling = UpdateInstaller()
    /// The version this copy reports. Nil for an unbundled binary, which can
    /// still check but is never offered an install.
    var currentVersion: AppVersion? = AppVersion.running
    /// Where the check timestamps and the automatic-check setting live.
    var defaults: UserDefaults = .standard
    /// Test seam: the clock due-ness is measured against.
    var now: () -> Date = { Date() }
    /// Starts the installed copy once this process exits.
    var relaunch: (URL) throws -> Void = { try Relauncher.relaunch($0) }
    /// Ends this process so the relauncher can start the new copy.
    var terminate: () -> Void = { NSApp.terminate(nil) }

    /// An automatic check is due a day after the last one that got an answer.
    nonisolated static let checkInterval: TimeInterval = 24 * 60 * 60
    /// No two automatic checks closer than this, whatever happened to the
    /// first: a Mac that is offline, or a GitHub that is rate-limiting, is
    /// asked again in an hour, not on every launch and every timer tick.
    nonisolated static let retryFloor: TimeInterval = 60 * 60

    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var checkedThisLaunch = false

    /// Nonisolated so views can default-construct one outside a main-actor
    /// context; every default above is a plain value, and a model nobody
    /// starts or presses makes no request.
    nonisolated init() {}

    // MARK: - Checking

    /// The Settings button: always asks, and reports a failure.
    func checkNow() {
        startCheck(reportingFailure: true)
    }

    /// The automatic path: asks only when a check is due, and stays silent if
    /// it fails — an offline Mac should not grow an error nobody asked for.
    func checkIfDue() {
        guard Self.isDue(enabled: Self.automaticChecksEnabled(in: defaults),
                         firstThisLaunch: !checkedThisLaunch,
                         lastSuccess: date(SettingsKeys.lastUpdateCheck),
                         lastAttempt: date(SettingsKeys.lastUpdateCheckAttempt),
                         now: now()) else { return }
        startCheck(reportingFailure: false)
    }

    /// Whether an automatic check should run now. It runs once per launch —
    /// so an update found yesterday is offered again after a restart rather
    /// than waiting out the day — and daily after the last answered check,
    /// with `retryFloor` between any two attempts. A timestamp in the future
    /// (the clock was set back) counts as no timestamp, so a wrong clock can
    /// never park checking.
    nonisolated static func isDue(enabled: Bool, firstThisLaunch: Bool, lastSuccess: Date?,
                      lastAttempt: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        if let lastAttempt, lastAttempt <= now, now.timeIntervalSince(lastAttempt) < retryFloor {
            return false
        }
        if firstThisLaunch { return true }
        guard let lastSuccess, lastSuccess <= now else { return true }
        return now.timeIntervalSince(lastSuccess) >= checkInterval
    }

    /// Reads the automatic-check setting, defaulting to on when never set.
    nonisolated static func automaticChecksEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: SettingsKeys.automaticUpdateChecks) as? Bool ?? true
    }

    private func startCheck(reportingFailure: Bool) {
        guard task == nil else { return }
        checkedThisLaunch = true
        let previous = phase
        phase = .checking
        defaults.set(now().timeIntervalSince1970, forKey: SettingsKeys.lastUpdateCheckAttempt)
        task = Task {
            await runCheck(reportingFailure: reportingFailure, previous: previous)
            task = nil
        }
    }

    private func runCheck(reportingFailure: Bool, previous: Phase) async {
        do {
            let release = try await checker.latestRelease()
            defaults.set(now().timeIntervalSince1970, forKey: SettingsKeys.lastUpdateCheck)
            if Self.isNewer(release.version, than: currentVersion) {
                available = release
                phase = .available
                DebugLog.log("Tokes: update available: \(release.version)")
            } else {
                available = nil
                phase = .upToDate
            }
        } catch {
            DebugLog.log("Tokes: update check failed: \(error.localizedDescription)")
            if reportingFailure {
                phase = .failed(error.localizedDescription)
            } else {
                // Put back what was showing. `checking` cannot be it: the
                // guard in startCheck means no check was already running.
                phase = previous
            }
        }
    }

    /// Whether `latest` is an update for a copy at `current`. An unversioned
    /// copy is never offered one: with nothing to compare against, "newer" is
    /// a guess, and the installer refuses a guess.
    nonisolated static func isNewer(_ latest: AppVersion, than current: AppVersion?) -> Bool {
        guard let current else { return false }
        return latest > current
    }

    // MARK: - Installing

    /// Downloads and verifies `available`, swaps it in, then restarts into it.
    func installAndRelaunch() {
        guard task == nil, let release = available, let current = currentVersion else { return }
        phase = .installing
        task = Task {
            await runInstall(release, replacing: current)
            task = nil
        }
    }

    private func runInstall(_ release: ReleaseInfo, replacing current: AppVersion) async {
        let installed: URL
        do {
            installed = try await installer.install(release, replacing: current)
        } catch {
            DebugLog.log("Tokes: update install failed: \(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
            return
        }
        DebugLog.log("Tokes: installed \(release.version) at \(installed.path); relaunching")
        do {
            try relaunch(installed)
        } catch {
            // The swap is done and cannot be undone from here; say what is true.
            available = nil
            phase = .failed("Tokes \(release.version) is installed, but Tokes couldn't restart "
                + "itself. Quit Tokes and open it again to finish.")
            return
        }
        phase = .relaunching
        terminate()
    }

    // MARK: - Scheduling

    /// Checks now if one is due, then looks again every hour. The timer only
    /// asks `checkIfDue`, so with automatic checks off it makes no request.
    func startAutomaticChecks() {
        checkIfDue()
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.retryFloor, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopAutomaticChecks() {
        timer?.invalidate()
        timer = nil
    }

    /// Waits for an in-flight check or install to settle; used by tests,
    /// harmless (returns immediately) when nothing is running.
    func settle() async {
        await task?.value
    }

    private func date(_ key: String) -> Date? {
        let seconds = defaults.double(forKey: key)
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    // MARK: - What the UI says

    /// The status line under the Settings button, and whether it is an error.
    /// Nil when there is nothing to say yet. Pure, so the copy for every phase
    /// is pinned without rendering a view.
    nonisolated static func statusLine(phase: Phase, available: ReleaseInfo?) -> (text: String, isError: Bool)? {
        switch phase {
        case .idle:
            return available.map { ("Tokes \($0.version) is available.", false) }
        case .checking:
            return ("Checking for updates…", false)
        case .upToDate:
            return ("Tokes is up to date.", false)
        case .available:
            return available.map { ("Tokes \($0.version) is available.", false) }
        case .installing:
            return ("Downloading and installing\(available.map { " Tokes \($0.version)" } ?? "")…", false)
        case .relaunching:
            return ("Restarting Tokes…", false)
        case .failed(let message):
            return (message, true)
        }
    }

    /// Whether the Install and Relaunch button is offered: there is a release
    /// to install and nothing is in flight.
    nonisolated static func offersInstall(phase: Phase, available: ReleaseInfo?) -> Bool {
        guard available != nil else { return false }
        switch phase {
        case .checking, .installing, .relaunching: return false
        case .idle, .upToDate, .available, .failed: return true
        }
    }

    /// Whether a check or an install is running, which disables both buttons.
    nonisolated static func isBusy(_ phase: Phase) -> Bool {
        switch phase {
        case .checking, .installing, .relaunching: return true
        case .idle, .upToDate, .available, .failed: return false
        }
    }

    /// The popover's update banner text, or nil when there is nothing to
    /// offer. Pure for the same reason `PopoverView.offersSettingsShortcut`
    /// is: the popover's subtree renders charts and cannot be inspected.
    nonisolated static func bannerText(available: ReleaseInfo?) -> String? {
        available.map { "Tokes \($0.version) is available" }
    }
}
