import Foundation
import XCTest

@testable import Tokes

final class AppVersionTests: XCTestCase {
    func testParsesPlainAndTagForms() {
        XCTAssertEqual(AppVersion("1.6.0")?.description, "1.6.0")
        XCTAssertEqual(AppVersion("v1.6.2")?.description, "1.6.2")
        XCTAssertEqual(AppVersion(" 1.6.1\n")?.description, "1.6.1")
    }

    /// The comparison is numeric per component. A string comparison gets every
    /// one of these wrong, and the first is the one that would strand users on
    /// 1.9 forever.
    func testOrdersNumericallyNotLexically() throws {
        let v = { (s: String) in try XCTUnwrap(AppVersion(s)) }
        XCTAssertLessThan(try v("1.9.0"), try v("1.10.0"))
        XCTAssertLessThan(try v("1.6.0"), try v("1.6.1"))
        XCTAssertLessThan(try v("1.6.9"), try v("1.7"))
        XCTAssertLessThan(try v("1.99.99"), try v("2.0.0"))
        XCTAssertLessThan(try v("1.6"), try v("1.6.0.1"))
        XCTAssertGreaterThan(try v("1.6.2"), try v("1.6.1"))
        XCTAssertFalse(try v("1.6.0") < v("1.6.0"))
    }

    func testTrailingZerosDoNotMakeADifferentVersion() throws {
        let short = try XCTUnwrap(AppVersion("1.6"))
        let long = try XCTUnwrap(AppVersion("1.6.0"))
        XCTAssertEqual(short, long)
        XCTAssertFalse(short < long)
        XCTAssertFalse(long < short)
        XCTAssertEqual(Set([short, long]).count, 1)
        XCTAssertNotEqual(AppVersion("1.6.0"), AppVersion("1.6.1"))
    }

    /// A tag that is not a version must not parse as one: `build-19` is a real
    /// tag in this repository, newer than v1.6.0 by date.
    func testRefusesAnythingThatIsNotDottedDigits() {
        for bad in ["", "v", "build-19", "1.6.0-beta", "1..6", "1.6.", ".1", "1.6.0.0.1",
                    "1.-6", "1.6a", "latest", "١.٦", "1.9999999999"] {
            XCTAssertNil(AppVersion(bad), "\(bad) parsed as a version")
        }
    }
}

final class GitHubReleaseClientTests: XCTestCase {
    /// The `releases/latest` answer for v1.6.0, trimmed to the fields that
    /// exist around the ones the client reads (captured 2026-11-30).
    static func body(tag: String = "v1.6.0", draft: Bool = false, prerelease: Bool = false,
                     assetName: String? = nil, downloadURL: String? = nil,
                     digest: String? = "sha256:dcebb690ba918cc2c23a31c11438dae50d2655452016c64770d53b82bd63921e",
                     pageURL: String? = nil) -> Data {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let name = assetName ?? "Tokes-\(version).zip"
        let url = downloadURL
            ?? "https://github.com/appideasDOTcom/tokes-app/releases/download/\(tag)/\(name)"
        let page = pageURL ?? "https://github.com/appideasDOTcom/tokes-app/releases/tag/\(tag)"
        let digestField = digest.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {
          "url": "https://api.github.com/repos/appideasDOTcom/tokes-app/releases/1",
          "html_url": "\(page)",
          "id": 1,
          "tag_name": "\(tag)",
          "name": "Tokes \(tag)",
          "draft": \(draft),
          "prerelease": \(prerelease),
          "body": "Developer ID signed and notarized.",
          "assets": [
            {
              "name": "\(name)",
              "content_type": "application/zip",
              "size": 2601534,
              "digest": \(digestField),
              "browser_download_url": "\(url)"
            }
          ]
        }
        """.utf8)
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    private func respond(status: Int = 200, headers: [String: String] = [:], body: Data) {
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                             headerFields: headers)!, body)
        }
    }

    // MARK: - The request

    func testAsksGitHubForTheLatestReleaseAnonymously() async throws {
        var seen: URLRequest?
        MockURLProtocol.handler = { request in
            seen = request
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: nil)!, Self.body())
        }
        _ = try await GitHubReleaseClient(session: mockSession()).latestRelease()

        let request = try XCTUnwrap(seen)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://api.github.com/repos/appideasDOTcom/tokes-app/releases/latest")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        // Anonymous: the update check must never carry the user's GitHub
        // token, even when Copilot monitoring has one.
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        // And says nothing about which version is asking.
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tokes/1.0")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
    }

    // MARK: - Reading the answer

    func testReadsTheReleaseAndItsDownload() async throws {
        respond(body: Self.body())
        let release = try await GitHubReleaseClient(session: mockSession()).latestRelease()

        XCTAssertEqual(release.version, AppVersion("1.6.0"))
        XCTAssertEqual(release.downloadURL.absoluteString,
                       "https://github.com/appideasDOTcom/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip")
        XCTAssertEqual(release.size, 2_601_534)
        XCTAssertEqual(release.sha256, "dcebb690ba918cc2c23a31c11438dae50d2655452016c64770d53b82bd63921e")
        XCTAssertEqual(release.pageURL.absoluteString,
                       "https://github.com/appideasDOTcom/tokes-app/releases/tag/v1.6.0")
    }

    func testPicksTheVersionedZipAmongOtherAssets() throws {
        let body = Data("""
        {"tag_name": "v1.6.2", "assets": [
          {"name": "Tokes-1.6.0.zip", "size": 1,
           "browser_download_url": "https://github.com/appideasDOTcom/tokes-app/releases/download/v1.6.2/Tokes-1.6.0.zip"},
          {"name": "notes.txt", "size": 2,
           "browser_download_url": "https://github.com/appideasDOTcom/tokes-app/releases/download/v1.6.2/notes.txt"},
          {"name": "Tokes-1.6.2.zip", "size": 3,
           "browser_download_url": "https://github.com/appideasDOTcom/tokes-app/releases/download/v1.6.2/Tokes-1.6.2.zip"}
        ]}
        """.utf8)
        let release = try GitHubReleaseClient.release(from: body)
        XCTAssertEqual(release.size, 3)
        XCTAssertTrue(release.downloadURL.absoluteString.hasSuffix("/v1.6.2/Tokes-1.6.2.zip"))
        // No digest and no page in this answer: the first is optional, the
        // second falls back to the releases list.
        XCTAssertNil(release.sha256)
        XCTAssertEqual(release.pageURL, GitHubReleaseClient.releasesPage)
    }

    func testAReleaseWithoutItsZipIsNotAnUpdate() {
        XCTAssertThrowsError(try GitHubReleaseClient.release(
            from: Self.body(assetName: "Tokes-1.5.0.zip"))) {
            XCTAssertEqual($0 as? UpdateError, .noDownload("1.6.0"))
        }
        XCTAssertThrowsError(try GitHubReleaseClient.release(
            from: Data(#"{"tag_name": "v1.4.2", "assets": []}"#.utf8))) {
            XCTAssertEqual($0 as? UpdateError, .noDownload("1.4.2"))
        }
    }

    /// The leftover `build-N` pre-releases and anything unfinished can never
    /// be offered, even if GitHub were to hand one back as "latest".
    func testRefusesReleasesThatAreNotFinalVersions() {
        for body in [Self.body(tag: "build-19"), Self.body(tag: "1.6.0"),
                     Self.body(prerelease: true), Self.body(draft: true)] {
            XCTAssertThrowsError(try GitHubReleaseClient.release(from: body)) {
                guard case .malformed = $0 as? UpdateError else {
                    return XCTFail("expected malformed, got \($0)")
                }
            }
        }
    }

    /// The download must live under this repository's releases on github.com.
    /// The signature check is what protects the install, but there is no
    /// reason to fetch from anywhere else to find that out.
    func testRefusesADownloadHostedAnywhereElse() {
        for url in ["https://evil.example/appideasDOTcom/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip",
                    "http://github.com/appideasDOTcom/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip",
                    "https://github.com/someone-else/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip",
                    "https://github.com.evil.example/appideasDOTcom/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip",
                    "file:///appideasDOTcom/tokes-app/releases/download/v1.6.0/Tokes-1.6.0.zip"] {
            XCTAssertThrowsError(try GitHubReleaseClient.release(from: Self.body(downloadURL: url)),
                                 url) {
                guard case .malformed = $0 as? UpdateError else {
                    return XCTFail("expected malformed for \(url), got \($0)")
                }
            }
        }
    }

    func testAPageLinkOffGitHubFallsBackToTheReleasesList() throws {
        let release = try GitHubReleaseClient.release(
            from: Self.body(pageURL: "https://evil.example/whats-new"))
        XCTAssertEqual(release.pageURL, GitHubReleaseClient.releasesPage)
    }

    func testOnlyAWellFormedSha256DigestIsUsed() {
        let hex = String(repeating: "ab", count: 32)
        XCTAssertEqual(GitHubReleaseClient.sha256(fromDigest: "sha256:\(hex)"), hex)
        XCTAssertEqual(GitHubReleaseClient.sha256(fromDigest: "sha256:\(hex.uppercased())"), hex)
        XCTAssertNil(GitHubReleaseClient.sha256(fromDigest: nil))
        XCTAssertNil(GitHubReleaseClient.sha256(fromDigest: "sha512:\(hex)"))
        XCTAssertNil(GitHubReleaseClient.sha256(fromDigest: "sha256:abc"))
        XCTAssertNil(GitHubReleaseClient.sha256(fromDigest: "sha256:" + String(repeating: "zz", count: 32)))
    }

    func testGarbageIsMalformed() {
        XCTAssertThrowsError(try GitHubReleaseClient.release(from: Data("<html>".utf8))) {
            XCTAssertEqual($0 as? UpdateError, .malformed("unexpected response"))
        }
    }

    // MARK: - Failures

    func testAnExhaustedAnonymousQuotaReadsAsRateLimited() async {
        respond(status: 403, headers: ["x-ratelimit-remaining": "0"], body: Data("{}".utf8))
        await assertFails(with: .rateLimited)
        respond(status: 429, body: Data("{}".utf8))
        await assertFails(with: .rateLimited)
    }

    func testAForbiddenAnswerWithQuotaLeftIsNotCalledRateLimiting() async {
        respond(status: 403, headers: ["x-ratelimit-remaining": "41"], body: Data("{}".utf8))
        await assertFails(with: .http(403))
        XCTAssertFalse(GitHubReleaseClient.isRateLimited(status: 403, remaining: nil))
        XCTAssertFalse(GitHubReleaseClient.isRateLimited(status: 200, remaining: "0"))
    }

    func testOtherStatusesAreReportedAsThemselves() async {
        respond(status: 404, body: Data(#"{"message": "Not Found"}"#.utf8))
        await assertFails(with: .http(404))
        respond(status: 500, body: Data())
        await assertFails(with: .http(500))
    }

    func testATransportFailureIsANetworkError() async {
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await GitHubReleaseClient(session: mockSession()).latestRelease()
            XCTFail("expected a network error")
        } catch {
            guard case .network = error as? UpdateError else {
                return XCTFail("expected network, got \(error)")
            }
        }
    }

    private func assertFails(with expected: UpdateError, file: StaticString = #filePath,
                             line: UInt = #line) async {
        do {
            _ = try await GitHubReleaseClient(session: mockSession()).latestRelease()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? UpdateError, expected, file: file, line: line)
        }
    }

    // MARK: - The pipeline publishes what the updater looks for

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    /// The updater finds a release by three names `publish.sh` chooses: the
    /// repository, the `v<version>` tag, and the `Tokes-<version>.zip` asset.
    /// Renaming any of them in the script would publish releases no installed
    /// copy can see, with every other test still green.
    func testPublishScriptUsesTheNamesTheUpdaterLooksFor() throws {
        let script = try source("scripts/publish.sh")
        XCTAssertTrue(script.contains("REPO=\(GitHubReleaseClient.repository)\n"))
        XCTAssertTrue(script.contains("TAG=\"v$VERSION\"\n"))
        XCTAssertTrue(script.contains("ASSET=\"Tokes-$VERSION.zip\"\n"))
    }

    /// The cask and the updater download the same file, and the cask tells
    /// Homebrew the app updates itself — without `auto_updates`, `brew
    /// upgrade` and the in-app updater would each replace the other's work.
    func testCaskTemplateMatchesTheUpdater() throws {
        let cask = try source("packaging/homebrew/tokes.rb")
        XCTAssertTrue(cask.contains(
            "url \"https://github.com\(GitHubReleaseClient.downloadPrefix)v#{version}/Tokes-#{version}.zip\""))
        XCTAssertTrue(cask.contains("\n  auto_updates true\n"))
    }
}
