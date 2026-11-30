import AppKit

/// App lifecycle: wires state, history, poller, and status item together at launch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusItemController?
    private var poller: UsagePoller?
    private var updates: UpdateModel?

    /// Registers factory defaults for user-configurable settings.
    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            SettingsKeys.refreshInterval: 60.0,
            SettingsKeys.menuBarLabel: MenuBarLabel.off.rawValue,
            SettingsKeys.copilotEnabled: false,
            SettingsKeys.copilotCredentialSource: CopilotCredentialSource.defaultSource().rawValue,
            SettingsKeys.copilotPlan: CopilotPlan.pro.rawValue,
            SettingsKeys.copilotCustomAllowance: 1500.0,
            SettingsKeys.showScopedWeekly: true,
            SettingsKeys.showSession: true,
            SettingsKeys.automaticUpdateChecks: true,
        ])
    }

    /// One-time settings migrations. Each step is a no-op once it has run.
    ///
    /// - The old `showLabel` toggle carries over to `menuBarLabel`: on became
    ///   "highest value", off became no label.
    /// - The Claude source selection and imported-file bookmark from builds
    ///   through 1.4.x are deleted. Claude has one source now, so whatever was
    ///   selected — manual token, imported file — the user lands on Claude
    ///   Code's own sign-in with nothing to choose.
    ///
    /// Must run *before* `registerDefaults`: `register(defaults:)` fills the
    /// registration domain, after which `object(forKey:)` returns the factory
    /// default instead of nil and "did the user ever set this?" can no longer
    /// be answered.
    static func migrateSettings(in defaults: UserDefaults = .standard) {
        if let wasShowing = defaults.object(forKey: SettingsKeys.legacyShowLabel) as? Bool {
            if defaults.object(forKey: SettingsKeys.menuBarLabel) == nil {
                defaults.set(wasShowing ? MenuBarLabel.highest.rawValue : MenuBarLabel.off.rawValue,
                             forKey: SettingsKeys.menuBarLabel)
            }
            defaults.removeObject(forKey: SettingsKeys.legacyShowLabel)
        }
        defaults.removeObject(forKey: SettingsKeys.legacyCredentialSource)
        defaults.removeObject(forKey: SettingsKeys.legacyClaudeCredentialFile)
    }

    /// Whether this launch is the app's first ever, decided from the
    /// *persistent* domain read by name — not `object(forKey:)`, because the
    /// registration domain is process-global and volatile: once anything has
    /// called `register(defaults:)`, every key reads as set through every
    /// `UserDefaults` instance and "did the user ever set this?" can no longer
    /// be asked that way. Any persisted configuration counts as evidence of a
    /// prior run, so an upgrade install that predates the marker key is never
    /// mistaken for a fresh one.
    static func isFirstRun(domainName: String = Bundle.main.bundleIdentifier
        ?? CredentialsProvider.manualService) -> Bool {
        let persisted = UserDefaults.standard.persistentDomain(forName: domainName) ?? [:]
        guard (persisted[SettingsKeys.didCompleteFirstRun] as? Bool) != true else { return false }
        let priorRunEvidence = [
            SettingsKeys.legacyCredentialSource, SettingsKeys.copilotEnabled,
            SettingsKeys.menuBarLabel, SettingsKeys.legacyShowLabel,
            SettingsKeys.legacyClaudeCredentialFile, SettingsKeys.copilotCredentialFile,
        ]
        return !priorRunEvidence.contains { persisted[$0] != nil }
    }

    /// Registers settings defaults and starts polling and the menu bar item.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let firstRun = Self.isFirstRun()  // before registerDefaults — see its doc comment
        Self.migrateSettings()  // before registerDefaults — see its doc comment
        Self.registerDefaults()
        UserDefaults.standard.set(true, forKey: SettingsKeys.didCompleteFirstRun)

        // The pasted Claude token older builds could store has no reader
        // left; don't leave it in the keychain.
        CredentialsProvider.removeLegacyManualToken(service: CredentialsProvider.manualService)

        DebugLog.log("Tokes launched")

        let state = AppState()
        let history = HistoryStore()
        state.samples = history.samples

        let poller = UsagePoller(state: state, history: history)
        self.poller = poller
        let updates = UpdateModel()
        self.updates = updates
        controller = StatusItemController(state: state, poller: poller, updates: updates)
        poller.start()
        // Looks for a newer release now (if one is due) and daily after;
        // makes no request at all when the user has turned that off.
        updates.startAutomaticChecks()

        // Open Settings on the very first launch: with Claude Code signed in
        // it confirms there is nothing to set up, and without it the first
        // thing the user sees is what is missing rather than a menu bar item
        // reporting a credentials error.
        if firstRun {
            controller?.openSettings()
        }
    }

    /// Stops the poll timer, its observers, and the update-check timer.
    func applicationWillTerminate(_ notification: Notification) {
        poller?.stop()
        updates?.stopAutomaticChecks()
    }
}
