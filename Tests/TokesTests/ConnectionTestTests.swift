import XCTest

@testable import Tokes

/// Settings' "Test Connection" buttons — the app's only self-diagnostic.
///
/// The buttons themselves cannot be pressed by a test: a SwiftUI action closure
/// in a view that is never rendered into a window never runs. What is asserted
/// here is everything the press does — obtain a token, fetch once, and turn
/// either result into the line the user reads. Both take an injected
/// `URLSession`, and the Claude one an injected token loader: the real loader
/// reads the user's own Claude Code sign-in, which is not a test's business.
final class ClaudeConnectionTestTests: XCTestCase {
    private let twoLimits = #"{"limits":[{"kind":"session","percent":24},{"kind":"weekly_all","percent":8}]}"#

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    private func respond(status: Int, body: String) {
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: status,
                             httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
    }

    private func outcome(token: String = "tok-123") async -> SettingsView.TestOutcome {
        await SettingsView.claudeTestOutcome(loadToken: { token }, session: mockSession())
    }

    // MARK: - Success

    func testAWorkingSignInReportsTheLimitCount() async {
        respond(status: 200, body: twoLimits)
        let result = await outcome()

        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.message, "Connected — 2 limits reported")
    }

    func testTheLoadedTokenIsTheOneSent() async {
        var authorization: String?
        MockURLProtocol.handler = { [twoLimits] request in
            authorization = request.value(forHTTPHeaderField: "Authorization")
            return (HTTPURLResponse(url: request.url!, statusCode: 200,
                                    httpVersion: nil, headerFields: nil)!, Data(twoLimits.utf8))
        }
        _ = await outcome(token: "tok-abc")

        XCTAssertEqual(authorization, "Bearer tok-abc")
    }

    // MARK: - Failure

    /// No Claude Code sign-in on this Mac: the loader's own message is what
    /// the user reads, and the API is never asked.
    func testAMissingSignInFailsBeforeAnyRequest() async {
        var requested = false
        MockURLProtocol.handler = { _ in
            requested = true
            throw URLError(.badServerResponse)
        }
        let result = await SettingsView.claudeTestOutcome(
            loadToken: { throw CredentialError.notFound }, session: mockSession())

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, CredentialError.notFound.errorDescription)
        XCTAssertFalse(requested, "no point asking the API with no token")
    }

    func testADeniedKeychainSaysSo() async {
        respond(status: 200, body: twoLimits)
        let result = await SettingsView.claudeTestOutcome(
            loadToken: { throw CredentialError.denied }, session: mockSession())

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, CredentialError.denied.errorDescription)
    }

    /// The reason someone presses this button: a sign-in that no longer works.
    func testARejectedTokenSurfacesTheUnauthorizedGuidance() async {
        respond(status: 401, body: "")
        let result = await outcome(token: "expired")

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, UsageError.unauthorized.errorDescription)
    }

    /// The fix for an expired sign-in is a *prompt*, not opening the app:
    /// Claude Code refreshes only during a request (measured 2026-09-28), so
    /// "open Claude Code" was advice that left the token dead.
    func testTheUnauthorizedGuidanceNamesThePrompt() {
        let text = UsageError.unauthorized.errorDescription ?? ""
        XCTAssertTrue(text.contains("Send Claude Code a prompt"), text)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("Settings"), text)
    }

    func testAServerErrorSurfacesItsStatus() async {
        respond(status: 500, body: "")
        let result = await outcome()

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, "Usage API returned HTTP 500.")
    }

    func testBeingOfflineSurfacesFoundationsMessage() async {
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let result = await outcome()

        XCTAssertFalse(result.passed)
        XCTAssertFalse(result.message.isEmpty)
    }
}

final class CopilotConnectionTestTests: XCTestCase {
    private let suite = "com.appideas.tokes.tests.copilotconntest"
    private var defaults: UserDefaults!
    private var directory: URL!
    private var file: ImportedCredentialFile!

    private let quota = """
        {"quota_snapshots": {"premium_interactions":
          {"entitlement": 7000, "credits_used": 37, "percent_remaining": 99.4, "unlimited": false}}}
        """

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        directory = TestFixtures.tempDirectory()
        file = ImportedCredentialFile(defaultsKey: "copilotConnTestBookmark",
                                      describing: "Copilot config", defaults: defaults)
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func respond(status: Int, body: String) {
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: status,
                             httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
    }

    private func outcome(_ source: CopilotCredentialSource,
                         pasted: String = "") async -> SettingsView.TestOutcome {
        await SettingsView.copilotTestOutcome(source: source, pastedToken: pasted,
                                              file: file, session: mockSession())
    }

    /// The Copilot success line quotes the credit detail rather than a percent,
    /// because "37 of 7,000 credits used" is the thing worth confirming.
    func testSuccessQuotesTheCreditDetail() async {
        respond(status: 200, body: quota)
        let result = await outcome(.manual, pasted: "gho_x")

        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.message, "Connected — 37 of 7,000 credits used")
    }

    /// A plan with no credit detail still has to produce a sentence.
    func testSuccessFallsBackToAPercentWhenThereIsNoDetail() async {
        respond(status: 200, body: #"{"quota_snapshots":{"premium_interactions":{"percent_remaining":75}}}"#)
        let result = await outcome(.manual, pasted: "gho_x")

        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.message, "Connected — 25% used")
    }

    func testAnImportedConfigIsReadAndUsed() async throws {
        let url = directory.appendingPathComponent("apps.json")
        try Data(#"{"github.com:Iv1.x":{"oauth_token":"ghu_file"}}"#.utf8).write(to: url)
        try file.store(url)

        var authorization: String?
        MockURLProtocol.handler = { [quota] request in
            authorization = request.value(forHTTPHeaderField: "Authorization")
            return (HTTPURLResponse(url: request.url!, statusCode: 200,
                                    httpVersion: nil, headerFields: nil)!, Data(quota.utf8))
        }
        let result = await outcome(.importedFile)

        XCTAssertTrue(result.passed)
        XCTAssertEqual(authorization, "token ghu_file")
    }

    func testAnEmptyPastedTokenFailsBeforeAnyRequest() async {
        let result = await outcome(.manual, pasted: "")
        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, CopilotCredentialError.manualMissing.errorDescription)
    }

    func testARejectedTokenSurfacesTheUnauthorizedGuidance() async {
        respond(status: 401, body: "")
        let result = await outcome(.manual, pasted: "expired")

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message, CopilotError.unauthorized.errorDescription)
    }

    func testNoImportedFileSaysSo() async {
        respond(status: 200, body: quota)
        let result = await outcome(.importedFile)

        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.message,
                       ImportedFileError.notImported("Copilot config").errorDescription)
    }
}
