import XCTest

@testable import Tokes

final class AppDelegateTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "TokesTests-defaults-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testRegisterDefaults() {
        AppDelegate.registerDefaults(in: defaults)

        XCTAssertEqual(defaults.double(forKey: SettingsKeys.refreshInterval), 60)
        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel), MenuBarLabel.off.rawValue)
        XCTAssertFalse(defaults.bool(forKey: SettingsKeys.copilotEnabled))
        XCTAssertEqual(defaults.string(forKey: SettingsKeys.copilotCredentialSource), "editor")
        // Claude has one source and no setting: registering a default here
        // would put back a key the migration deletes.
        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyCredentialSource))
        XCTAssertTrue(defaults.bool(forKey: SettingsKeys.showScopedWeekly))
        XCTAssertTrue(defaults.bool(forKey: SettingsKeys.showSession))
        // Automatic update checks are on for a fresh install, and the model
        // agrees with the registered default when nothing is stored.
        XCTAssertEqual(defaults.object(forKey: SettingsKeys.automaticUpdateChecks) as? Bool, true)
        XCTAssertTrue(UpdateModel.automaticChecksEnabled(in: defaults))
    }

    func testMigrationCarriesTheOldToggleOver() {
        defaults.set(true, forKey: SettingsKeys.legacyShowLabel)
        AppDelegate.migrateSettings(in: defaults)

        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.highest.rawValue)
        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyShowLabel))
    }

    func testMigrationOfTheOffToggleLeavesTheLabelOff() {
        defaults.set(false, forKey: SettingsKeys.legacyShowLabel)
        AppDelegate.migrateSettings(in: defaults)

        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel), MenuBarLabel.off.rawValue)
        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyShowLabel))
    }

    func testMigrationLeavesAnUntouchedInstallAtItsDefault() {
        AppDelegate.migrateSettings(in: defaults)
        XCTAssertNil(defaults.object(forKey: SettingsKeys.menuBarLabel))

        AppDelegate.registerDefaults(in: defaults)
        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel), MenuBarLabel.off.rawValue)
    }

    func testMigrationNeverOverwritesAnExplicitChoice() {
        defaults.set(MenuBarLabel.copilot.rawValue, forKey: SettingsKeys.menuBarLabel)
        defaults.set(true, forKey: SettingsKeys.legacyShowLabel)

        AppDelegate.migrateSettings(in: defaults)

        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.copilot.rawValue)
        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyShowLabel))
    }

    func testMigrationIsIdempotent() {
        defaults.set(true, forKey: SettingsKeys.legacyShowLabel)
        AppDelegate.migrateSettings(in: defaults)
        defaults.set(MenuBarLabel.session.rawValue, forKey: SettingsKeys.menuBarLabel)

        AppDelegate.migrateSettings(in: defaults)  // a later launch

        XCTAssertEqual(defaults.string(forKey: SettingsKeys.menuBarLabel),
                       MenuBarLabel.session.rawValue)
    }

    // MARK: - Claude source settings from builds through 1.4.x

    /// Whatever source an older build had selected — a pasted token, an
    /// imported file — the keys go, and the user is on Claude Code's sign-in
    /// with nothing to choose.
    func testMigrationDeletesTheRetiredClaudeSourceSettings() {
        defaults.set("manual", forKey: SettingsKeys.legacyCredentialSource)
        defaults.set(Data([1, 2, 3]), forKey: SettingsKeys.legacyClaudeCredentialFile)

        AppDelegate.migrateSettings(in: defaults)

        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyCredentialSource))
        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyClaudeCredentialFile))
    }

    /// The key names are what older builds wrote to disk. A rename here would
    /// compile, pass every other test, and leave the stale keys in place.
    func testTheRetiredKeysAreTheOnesOlderBuildsWrote() {
        XCTAssertEqual(SettingsKeys.legacyCredentialSource, "credentialSource")
        XCTAssertEqual(SettingsKeys.legacyClaudeCredentialFile, "claudeCredentialFileBookmark")
    }

    /// The Claude cleanup must not ride on the `showLabel` step's early exit,
    /// and must leave Copilot's source and bookmark alone.
    func testClaudeCleanupRunsWithoutTheOldToggleAndSparesCopilot() {
        defaults.set("importedFile", forKey: SettingsKeys.legacyCredentialSource)
        defaults.set("githubApp", forKey: SettingsKeys.copilotCredentialSource)
        defaults.set(Data([9]), forKey: SettingsKeys.copilotCredentialFile)

        AppDelegate.migrateSettings(in: defaults)

        XCTAssertNil(defaults.object(forKey: SettingsKeys.legacyCredentialSource))
        XCTAssertEqual(defaults.string(forKey: SettingsKeys.copilotCredentialSource), "githubApp")
        XCTAssertEqual(defaults.data(forKey: SettingsKeys.copilotCredentialFile), Data([9]))
    }
}
