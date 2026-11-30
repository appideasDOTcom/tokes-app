import ServiceManagement
import SwiftUI

/// Settings form: Claude and Copilot connections, refresh interval,
/// menu bar label, launch at login, and software update.
///
/// Claude has no credential controls: its one source is Claude Code's own
/// sign-in, read automatically, so the section is an explanation and a Test
/// Connection button. Copilot keeps a source picker.
struct SettingsView: View {
    let onCredentialsChanged: () -> Void
    /// Software update state. The app passes the one model the popover and
    /// the daily check share; the default is inert until a button is pressed,
    /// and a test that presses one injects a model with a scripted checker.
    var updates = UpdateModel()

    /// The keychain slot the Copilot manual-token field and the GitHub sign-in
    /// read and write. Injectable so a test that renders this view does not
    /// read the items the installed app owns — `onAppear` reads them on every
    /// render.
    var keychainService = CredentialsProvider.manualService
    /// Domain the imported-file bookmark lives in. Injectable for the same
    /// reason: `onAppear` resolves the bookmark to show its path, and a test
    /// has no business resolving the real one.
    var bookmarkDefaults: UserDefaults = .standard
    /// Session the Test Connection buttons use; injectable for tests.
    var testSession: URLSession = .shared
    /// How the Claude Test Connection button obtains a token. The real loader
    /// reads the user's Claude Code sign-in, so anything that presses the
    /// button in a test must replace it.
    var loadClaudeToken: () throws -> String = { try CredentialsProvider.loadClaudeCodeToken().0 }
    /// What the Launch at login toggle does, and how its current truth is read
    /// back after a failure. Injectable so a test flipping the toggle cannot
    /// register the test runner as a real login item.
    var setLaunchAtLogin: (Bool) throws -> Void = { enable in
        if enable {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
    var launchAtLoginStatus: () -> Bool = { SMAppService.mainApp.status == .enabled }

    /// ViewInspector's live-view hook; dormant outside tests (see Inspection).
    let inspection = Inspection<Self>()

    @AppStorage(SettingsKeys.refreshInterval) private var refreshInterval: Double = 60
    @AppStorage(SettingsKeys.menuBarLabel) private var menuBarLabel = MenuBarLabel.off.rawValue
    @AppStorage(SettingsKeys.copilotEnabled) private var copilotEnabled = false
    @AppStorage(SettingsKeys.copilotCredentialSource) private var copilotCredentialSource = CopilotCredentialSource.defaultSource().rawValue
    @AppStorage(SettingsKeys.showScopedWeekly) private var showScopedWeekly = true
    @AppStorage(SettingsKeys.showSession) private var showSession = true

    @State private var testing = false
    @State private var testResult: String?
    @State private var testPassed = false
    @State private var copilotToken = ""
    @State private var copilotTokenSaved = false
    @State private var copilotTesting = false
    @State private var copilotTestResult: String?
    @State private var copilotTestPassed = false
    @State private var copilotImportPath: String?
    @State private var copilotImportError: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @AppStorage(SettingsKeys.copilotPlan) private var copilotPlan = CopilotPlan.pro.rawValue
    @AppStorage(SettingsKeys.copilotCustomAllowance) private var copilotCustomAllowance = 1500.0
    @StateObject private var githubModel = GitHubConnectModel()

    /// Computed rather than stored so it can pick up `bookmarkDefaults`;
    /// `ImportedCredentialFile` keeps no state of its own beyond that domain,
    /// so rebuilding one per access costs nothing.
    private var copilotFile: ImportedCredentialFile {
        ImportedCredentialFile(defaultsKey: SettingsKeys.copilotCredentialFile,
                               describing: "Copilot config", defaults: bookmarkDefaults)
    }

    /// Menu bar options offered for the current Copilot / scoped-weekly /
    /// session toggles.
    private var availableLabels: [MenuBarLabel] {
        MenuBarLabel.available(copilotEnabled: copilotEnabled, showScopedWeekly: showScopedWeekly,
                               showSession: showSession)
    }

    var body: some View {
        Form {
            // First, not last. The form is a fixed 460x620 and scrolls: at the
            // bottom this section sat below the fold (measured in a render),
            // so the popover's "Update…" button opened a window whose Install
            // button had to be scrolled to. Up here the offer, the progress
            // and any failure are in view the moment Settings opens.
            UpdateSection(model: updates)

            Section("Claude Connection") {
                Text(Self.claudeConnectionHelp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(testing ? "Testing…" : "Test Connection") { testConnection() }
                        .disabled(testing)
                    if let testResult {
                        Text(testResult)
                            .font(.caption)
                            .foregroundStyle(testPassed ? AnyShapeStyle(.green) : AnyShapeStyle(.red))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Section("GitHub Copilot") {
                Toggle("Also monitor Copilot premium requests", isOn: $copilotEnabled)

                if copilotEnabled {
                    Picker("Credentials", selection: $copilotCredentialSource) {
                        ForEach(CopilotCredentialSource.allCases, id: \.self) { source in
                            Text(source.displayName).tag(source.rawValue)
                        }
                    }
                    .pickerStyle(.radioGroup)

                    copilotCredentialControls

                    HStack(spacing: 8) {
                        Button(copilotTesting ? "Testing…" : "Test Connection") { testCopilotConnection() }
                            .disabled(copilotTesting)
                        if let copilotTestResult {
                            Text(copilotTestResult)
                                .font(.caption)
                                .foregroundStyle(copilotTestPassed ? AnyShapeStyle(.green) : AnyShapeStyle(.red))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Section("Behavior") {
                Picker("Refresh every", selection: $refreshInterval) {
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("2 minutes").tag(120.0)
                    Text("5 minutes").tag(300.0)
                    Text("15 minutes").tag(900.0)
                }
                Picker("Show in menu bar", selection: $menuBarLabel) {
                    ForEach(availableLabels, id: \.self) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                }
                Toggle("Show session limit (5 hr)", isOn: $showSession)
                Toggle("Show model-specific weekly limit (e.g. Weekly Fable)", isOn: $showScopedWeekly)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enable in
                        do {
                            try setLaunchAtLogin(enable)
                        } catch {
                            launchAtLogin = launchAtLoginStatus()
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
        .onAppear {
            normalizeCopilotSource()
            copilotToken = CredentialsProvider.readManualToken(
                service: keychainService,
                account: CopilotCredentialsProvider.manualAccount) ?? ""
            copilotImportPath = copilotFile.displayPath
            githubModel.keychainService = keychainService
            githubModel.refreshConnectionState()
            normalizeMenuBarLabel()
        }
        // Turning off Copilot, the scoped weekly limit, or the session limit
        // removes its menu bar option; a selection left pointing at it would
        // render the picker blank.
        .onChange(of: copilotEnabled) { _, _ in normalizeMenuBarLabel() }
        .onChange(of: showScopedWeekly) { _, _ in normalizeMenuBarLabel() }
        .onChange(of: showSession) { _, _ in normalizeMenuBarLabel() }
        .onChange(of: copilotCredentialSource) { _, _ in
            copilotTokenSaved = false
            copilotTestResult = nil
            onCredentialsChanged()
        }
        .onReceive(inspection.notice) { self.inspection.visit(self, $0) }
    }

    // MARK: - Per-source controls

    /// What the Claude section says in place of controls. One string, and a
    /// `static` one, so a test can pin the instruction that matters — an
    /// expired sign-in is fixed by *sending a prompt*, not by opening the app.
    static let claudeConnectionHelp = "Tokes uses your Claude Code sign-in — there is nothing "
        + "to set up. macOS may ask you to allow keychain access the first time. If the "
        + "sign-in expires, send Claude Code a prompt and it refreshes itself; Tokes picks "
        + "up the new one on its next refresh."

    @ViewBuilder
    private var copilotCredentialControls: some View {
        switch CopilotCredentialSource(rawValue: copilotCredentialSource) ?? .manual {
        case .githubApp:
            githubSignInControls
        case .editor:
            Text("Reads the token your editor's Copilot plugin keeps in ~/.config/github-copilot, falling back to the GitHub CLI.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .importedFile:
            importControls(
                path: copilotImportPath,
                error: copilotImportError,
                help: "Pick your Copilot plugin's config file, normally "
                    + "~/.config/github-copilot/apps.json (older plugins write hosts.json). "
                    + "Tokes re-reads it on every refresh.",
                importTitle: "Import Copilot Config",
                importMessage: "Choose ~/.config/github-copilot/apps.json",
                directory: RealHome.url.appendingPathComponent(".config/github-copilot"),
                file: copilotFile,
                setPath: { copilotImportPath = $0 },
                setError: { copilotImportError = $0 })
        case .manual:
            SecureField("GitHub token", text: $copilotToken)
            HStack(spacing: 8) {
                Button("Save Token") {
                    copilotTokenSaved = CredentialsProvider.saveManualToken(
                        copilotToken, service: keychainService,
                        account: CopilotCredentialsProvider.manualAccount)
                    onCredentialsChanged()
                }
                .disabled(copilotToken.isEmpty)
                if copilotTokenSaved {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    /// The device-flow sign-in, phase by phase. All state and transitions live
    /// in `GitHubConnectModel`; this renders the current phase and forwards
    /// button presses.
    @ViewBuilder
    private var githubSignInControls: some View {
        switch githubModel.phase {
        case .idle:
            Text("Sign in with your GitHub account. Tokes asks for read-only access "
                + "to your plan's billing usage — nothing else — and shows your "
                + "Copilot allowance consumption from GitHub's billing reports.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Sign in with GitHub…") {
                githubModel.connect(onChange: onCredentialsChanged)
            }
        case .requesting:
            Text("Contacting GitHub…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .awaitingUser(let userCode, let verificationURI):
            Text("Enter this code at \(verificationURI):")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(userCode)
                    .font(.system(.title2, design: .monospaced))
                    .textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(userCode, forType: .string)
                }
            }
            HStack(spacing: 8) {
                Button("Open GitHub") {
                    if let url = URL(string: verificationURI) {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Cancel") { githubModel.cancel() }
                Text("Waiting for you to authorize…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .connected(let login):
            HStack(spacing: 8) {
                Label("Connected as \(login)", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Button("Disconnect") {
                    githubModel.disconnect(onChange: onCredentialsChanged)
                }
            }
            copilotPlanControls
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try Again") {
                githubModel.connect(onChange: onCredentialsChanged)
            }
        }
    }

    /// Plan picker (and the custom allowance field it can reveal). GitHub's
    /// usage reports carry no entitlement and the plan is not queryable, so
    /// the percentage is measured against this selection.
    @ViewBuilder
    private var copilotPlanControls: some View {
        Picker("Plan", selection: $copilotPlan) {
            ForEach(CopilotPlan.allCases, id: \.rawValue) { plan in
                Text(plan.displayName).tag(plan.rawValue)
            }
        }
        if CopilotPlan(rawValue: copilotPlan) == .custom {
            TextField("Included monthly allowance", value: $copilotCustomAllowance,
                      format: .number)
        }
        Text("GitHub's usage report doesn't include your plan's allowance, so "
            + "the percentage is measured against the plan you pick here.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Import / forget buttons plus the current selection.
    @ViewBuilder
    private func importControls(path: String?,
                                error: String?,
                                help: String,
                                importTitle: String,
                                importMessage: String,
                                directory: URL,
                                file: ImportedCredentialFile,
                                setPath: @escaping (String?) -> Void,
                                setError: @escaping (String?) -> Void) -> some View {
        Text(help)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: 8) {
            Button(path == nil ? "Choose File…" : "Choose Another File…") {
                setError(nil)
                let picked = file.runImportPanel(title: importTitle,
                                                 message: importMessage,
                                                 startingAt: directory)
                switch Self.importOutcome(picked: picked, into: file) {
                case .cancelled:
                    break
                case .imported(let path):
                    setPath(path)
                    onCredentialsChanged()
                case .failed(let message):
                    setError(message)
                }
            }
            if path != nil {
                Button("Forget") {
                    Self.forget(file)
                    setPath(nil)
                    setError(nil)
                    onCredentialsChanged()
                }
            }
        }

        if let path {
            Label(path, systemImage: "doc.badge.gearshape")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        if let error {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Import / forget

    /// What the Choose File… button did with what the panel returned.
    enum ImportOutcome: Equatable {
        case cancelled
        case imported(path: String)
        case failed(message: String)
    }

    /// Everything the Choose File… button does after the open panel answers.
    ///
    /// Extracted for the same reason the connection tests were: a button in a
    /// view that is never rendered into a window can never be pressed. The
    /// modal itself stays untestable and stays in the view; this is the half
    /// that decides whether an import happened, and it is the half that writes
    /// to storage the credential providers read.
    ///
    /// A failure leaves the previously imported file alone — `store` either
    /// replaces the bookmark or throws before touching it — so the path label
    /// keeps showing the file that still works.
    static func importOutcome(picked: URL?, into file: ImportedCredentialFile) -> ImportOutcome {
        guard let picked else { return .cancelled }
        do {
            try file.store(picked)
            return .imported(path: picked.path)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// What the Forget button does to storage. One line, but the line the
    /// credential providers see: after it, the selected source resolves to
    /// `notImported` rather than to a bookmark nothing points at.
    static func forget(_ file: ImportedCredentialFile) {
        file.clear()
    }

    // MARK: - Normalization

    /// Rewrites a stored Copilot source this build has never heard of as
    /// `manual` — the arm the per-source controls already fall back to — so
    /// the radio group never renders with nothing selected.
    private func normalizeCopilotSource() {
        if CopilotCredentialSource(rawValue: copilotCredentialSource) == nil {
            copilotCredentialSource = CopilotCredentialSource.manual.rawValue
        }
    }

    /// Drops the menu bar selection back to "Highest value" when the measurement
    /// it names is no longer offered.
    private func normalizeMenuBarLabel() {
        let selection = MenuBarLabel(rawValue: menuBarLabel) ?? .off
        let valid = selection.normalized(copilotEnabled: copilotEnabled,
                                         showScopedWeekly: showScopedWeekly,
                                         showSession: showSession)
        if valid.rawValue != menuBarLabel { menuBarLabel = valid.rawValue }
    }

    // MARK: - Connection tests

    /// The outcome of one Test Connection press: what the inline label says and
    /// whether it says it in green.
    struct TestOutcome: Equatable {
        let passed: Bool
        let message: String
    }

    /// Everything a Claude Test Connection press does, minus the `@State`
    /// bookkeeping — read the Claude Code sign-in, fetch once, and turn either
    /// result into the line the user reads.
    ///
    /// Extracted from the button because a button in a view that is never
    /// rendered into a window can never be pressed, and this is the only
    /// self-diagnostic the app has. `loadToken` and `session` are why it can
    /// be tested at all: the real loader reads the user's own sign-in and the
    /// real session reaches the network.
    static func claudeTestOutcome(loadToken: () throws -> String,
                                  session: URLSession) async -> TestOutcome {
        do {
            let token = try loadToken()
            let snapshot = try await UsageClient(session: session).fetch(token: token)
            return TestOutcome(passed: true,
                               message: "Connected — \(snapshot.limits.count) limits reported")
        } catch {
            return TestOutcome(passed: false, message: error.localizedDescription)
        }
    }

    /// The Copilot half of `claudeTestOutcome`, same reasoning. The
    /// `githubApp` source runs its whole pipeline (stored tokens, refresh,
    /// billing report) rather than resolving a token first, because that
    /// pipeline owns its auth.
    static func copilotTestOutcome(source: CopilotCredentialSource,
                                   pastedToken: String,
                                   file: ImportedCredentialFile,
                                   session: URLSession,
                                   keychainService: String = CredentialsProvider.manualService,
                                   defaults: UserDefaults = .standard) async -> TestOutcome {
        do {
            if source == .githubApp {
                let fetcher = GitHubBillingFetcher()
                fetcher.keychainService = keychainService
                fetcher.defaults = defaults
                fetcher.billing = CopilotBillingClient(session: session)
                fetcher.deviceAuth = GitHubDeviceAuth(session: session)
                let limit = try await fetcher.fetch()
                let detail = limit.detail ?? "\(Int(limit.percent.rounded()))% used"
                return TestOutcome(passed: true, message: "Connected — \(detail)")
            }
            let token: String
            switch source {
            case .githubApp:
                // Handled above; the switch still needs the case to stay exhaustive.
                throw CopilotCredentialError.sourceUnavailable
            case .manual:
                guard !pastedToken.isEmpty else { throw CopilotCredentialError.manualMissing }
                token = pastedToken
            case .importedFile:
                token = try CopilotCredentialsProvider.loadImportedToken(from: file)
            case .editor:
                token = try CopilotCredentialsProvider().loadEditorToken()
            }
            let limit = try await CopilotClient(session: session).fetch(token: token)
            let detail = limit.detail ?? "\(Int(limit.percent.rounded()))% used"
            return TestOutcome(passed: true, message: "Connected — \(detail)")
        } catch {
            return TestOutcome(passed: false, message: error.localizedDescription)
        }
    }

    /// Fetches Copilot usage once with the selected credentials and reports the result inline.
    private func testCopilotConnection() {
        copilotTesting = true
        copilotTestResult = nil
        let source = CopilotCredentialSource(rawValue: copilotCredentialSource) ?? .manual
        let pastedToken = copilotToken
        let file = copilotFile
        let session = testSession
        let service = keychainService
        Task {
            let outcome = await Self.copilotTestOutcome(source: source, pastedToken: pastedToken,
                                                        file: file, session: session,
                                                        keychainService: service)
            await MainActor.run {
                copilotTestPassed = outcome.passed
                copilotTestResult = outcome.message
                copilotTesting = false
            }
        }
    }

    /// Fetches usage once with the Claude Code sign-in and reports the result inline.
    private func testConnection() {
        testing = true
        testResult = nil
        let loadToken = loadClaudeToken
        let session = testSession
        Task {
            let outcome = await Self.claudeTestOutcome(loadToken: loadToken, session: session)
            await MainActor.run {
                testPassed = outcome.passed
                testResult = outcome.message
                testing = false
            }
        }
    }
}
