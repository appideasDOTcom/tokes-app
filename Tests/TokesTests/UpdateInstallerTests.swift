import CryptoKit
import Foundation
import XCTest

@testable import Tokes

/// Builds throwaway signed app bundles and release zips for the installer
/// tests. Everything is ad-hoc signed on the spot with `codesign`, so there is
/// no binary fixture in the repository and no real signing identity involved.
enum UpdateFixtures {
    /// A requirement an ad-hoc fixture can satisfy. The app's own requirement
    /// (`CodeSignature.releaseRequirement`) is one it never can, which is the
    /// point of several tests below.
    static let fixtureRequirement = "identifier \"com.appideas.tokes\""

    static func run(_ tool: String, _ arguments: [String], file: StaticString = #filePath,
                    line: UInt = #line) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(tool) \(arguments) failed",
                       file: file, line: line)
    }

    /// Writes `Tokes.app` (or `name`) into `directory`: a real Mach-O
    /// executable, an Info.plist carrying `version`, and a marker resource so
    /// a test can tell which bundle ended up where.
    @discardableResult
    static func makeApp(in directory: URL, version: String, marker: String,
                        name: String = "Tokes.app", sign: Bool = true) throws -> URL {
        let app = directory.appendingPathComponent(name, isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                         to: macOS.appendingPathComponent("Tokes"))
        let info: [String: Any] = [
            "CFBundleExecutable": "Tokes",
            "CFBundleIdentifier": "com.appideas.tokes",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data(marker.utf8).write(to: resources.appendingPathComponent("marker.txt"))
        if sign {
            try run("/usr/bin/codesign", ["--force", "-s", "-", app.path])
        }
        return app
    }

    /// Zips the way `scripts/release.sh` does.
    static func zip(_ app: URL, to zip: URL) throws -> Data {
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        return try Data(contentsOf: zip)
    }

    static func marker(of app: URL) -> String? {
        try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"),
                    encoding: .utf8)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func release(_ version: String, zip: Data, size: Int? = nil, sha256: String? = nil,
                        url: String? = nil) -> ReleaseInfo {
        ReleaseInfo(
            version: AppVersion(version)!,
            downloadURL: URL(string: url
                ?? "https://github.com/appideasDOTcom/tokes-app/releases/download/v\(version)/Tokes-\(version).zip")!,
            size: size ?? zip.count, sha256: sha256,
            pageURL: GitHubReleaseClient.releasesPage)
    }
}

final class CodeSignatureTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = TestFixtures.tempDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    /// The requirement is the whole trust decision, so its terms are pinned
    /// one by one: dropping any of them widens what Tokes will install.
    func testTheReleaseRequirementDemandsAppleTeamBundleAndNotarization() {
        let requirement = CodeSignature.releaseRequirement
        XCTAssertTrue(requirement.hasPrefix("anchor apple generic and "))
        XCTAssertTrue(requirement.contains("identifier \"com.appideas.tokes\""))
        XCTAssertTrue(requirement.contains("certificate leaf[subject.OU] = \"636YZVZ34J\""))
        // Developer ID intermediate and Developer ID Application leaf.
        XCTAssertTrue(requirement.contains("certificate 1[field.1.2.840.113635.100.6.2.6] exists"))
        XCTAssertTrue(requirement.contains("certificate leaf[field.1.2.840.113635.100.6.1.13] exists"))
        XCTAssertTrue(requirement.hasSuffix(" and notarized"))
        XCTAssertFalse(requirement.contains(" or "))
    }

    func testAnIntactBundleSatisfyingTheRequirementPasses() throws {
        let app = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new")
        XCTAssertNoThrow(try CodeSignature.verify(app, requirement: UpdateFixtures.fixtureRequirement))
    }

    /// The case that matters most: a correctly signed bundle that is simply
    /// not ours. Ad-hoc here; the same refusal covers any other developer's
    /// certificate, because the requirement names the team.
    func testABundleNotSignedByAPPideasFailsTheReleaseRequirement() throws {
        let app = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new")
        XCTAssertThrowsError(try CodeSignature.verify(app, requirement: CodeSignature.releaseRequirement)) {
            guard case .signature = $0 as? UpdateError else {
                return XCTFail("expected a signature error, got \($0)")
            }
        }
    }

    func testAnUnsignedBundleFails() throws {
        let app = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new", sign: false)
        XCTAssertThrowsError(try CodeSignature.verify(app, requirement: UpdateFixtures.fixtureRequirement))
    }

    func testAWrongIdentifierFails() throws {
        let app = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new")
        XCTAssertThrowsError(try CodeSignature.verify(app, requirement: "identifier \"com.example.other\""))
    }

    /// Each tampering is done after signing, so the signature is genuine and
    /// the content no longer matches it.
    func testTamperingAfterSigningFails() throws {
        let changedResource = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new",
                                                         name: "A.app")
        try Data("evil".utf8).write(
            to: changedResource.appendingPathComponent("Contents/Resources/marker.txt"))

        let addedResource = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new",
                                                       name: "B.app")
        try Data("evil".utf8).write(
            to: addedResource.appendingPathComponent("Contents/Resources/extra.dylib"))

        let changedPlist = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new",
                                                      name: "C.app")
        let plist = changedPlist.appendingPathComponent("Contents/Info.plist")
        try Data(String(contentsOf: plist, encoding: .utf8)
            .replacingOccurrences(of: "9.9.9", with: "9.9.8").utf8).write(to: plist)

        let changedCode = try UpdateFixtures.makeApp(in: dir, version: "9.9.9", marker: "new",
                                                     name: "D.app")
        let binary = changedCode.appendingPathComponent("Contents/MacOS/Tokes")
        var bytes = try Data(contentsOf: binary)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: binary)

        for app in [changedResource, addedResource, changedPlist, changedCode] {
            XCTAssertThrowsError(
                try CodeSignature.verify(app, requirement: UpdateFixtures.fixtureRequirement),
                app.lastPathComponent) {
                guard case .signature = $0 as? UpdateError else {
                    return XCTFail("expected a signature error for \(app.lastPathComponent), got \($0)")
                }
            }
        }
    }

    func testAMissingBundleFails() {
        XCTAssertThrowsError(try CodeSignature.verify(dir.appendingPathComponent("Nope.app"),
                                                      requirement: UpdateFixtures.fixtureRequirement))
    }
}

final class UpdateInstallerTests: XCTestCase {
    private var dir: URL!
    /// The "installed" copy the installer is pointed at.
    private var installed: URL!
    private var requests = 0

    override func setUpWithError() throws {
        dir = TestFixtures.tempDirectory()
        let applications = dir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        installed = try UpdateFixtures.makeApp(in: applications, version: "1.0.0", marker: "old")
        requests = 0
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func installer(requirement: String = UpdateFixtures.fixtureRequirement) -> UpdateInstaller {
        UpdateInstaller(session: mockSession(), destination: installed, requirement: requirement)
    }

    /// A signed fixture release, zipped.
    private func releaseZip(version: String = "2.0.0", marker: String = "new",
                            sign: Bool = true) throws -> Data {
        let build = dir.appendingPathComponent("build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let app = try UpdateFixtures.makeApp(in: build, version: version, marker: marker, sign: sign)
        return try UpdateFixtures.zip(app, to: build.appendingPathComponent("Tokes.zip"))
    }

    private func serve(_ data: Data, status: Int = 200) {
        MockURLProtocol.handler = { [weak self] request in
            self?.requests += 1
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                    headerFields: nil)!, data)
        }
    }

    private var current: AppVersion { AppVersion("1.0.0")! }

    /// The installed copy is exactly as it was: same marker, still validly
    /// signed. Every refusal below ends with this.
    private func assertUntouched(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(UpdateFixtures.marker(of: installed), "old", file: file, line: line)
        XCTAssertNoThrow(try CodeSignature.verify(installed,
                                                  requirement: UpdateFixtures.fixtureRequirement),
                         file: file, line: line)
    }

    private func assertInstallFails(_ release: ReleaseInfo, installer: UpdateInstaller? = nil,
                                    file: StaticString = #filePath, line: UInt = #line,
                                    _ matches: (UpdateError) -> Bool) async {
        do {
            _ = try await (installer ?? self.installer()).install(release, replacing: current)
            XCTFail("the install went through", file: file, line: line)
        } catch {
            guard let error = error as? UpdateError, matches(error) else {
                return XCTFail("unexpected error: \(error)", file: file, line: line)
            }
        }
        assertUntouched(file: file, line: line)
    }

    // MARK: - The whole path

    func testInstallsAVerifiedNewerReleaseOverTheCurrentCopy() async throws {
        let zip = try releaseZip()
        serve(zip)
        let release = UpdateFixtures.release("2.0.0", zip: zip, sha256: UpdateFixtures.sha256(zip))

        let result = try await installer().install(release, replacing: current)

        XCTAssertEqual(result, installed)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(UpdateFixtures.marker(of: installed), "new")
        let info = NSDictionary(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(info?["CFBundleShortVersionString"] as? String, "2.0.0")
        // What landed is still a validly signed bundle — the swap moved it whole.
        XCTAssertNoThrow(try CodeSignature.verify(installed,
                                                  requirement: UpdateFixtures.fixtureRequirement))
        // Nothing else is left beside it: not the zip, not the old copy.
        let siblings = try FileManager.default.contentsOfDirectory(
            atPath: installed.deletingLastPathComponent().path)
        XCTAssertEqual(siblings, ["Tokes.app"])
    }

    func testTheDownloadRequestIsAnonymous() async throws {
        let zip = try releaseZip()
        var seen: URLRequest?
        MockURLProtocol.handler = { request in
            seen = request
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: nil)!, zip)
        }
        _ = try await installer().install(UpdateFixtures.release("2.0.0", zip: zip), replacing: current)
        let request = try XCTUnwrap(seen)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://github.com/appideasDOTcom/tokes-app/releases/download/v2.0.0/Tokes-2.0.0.zip")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tokes/1.0")
    }

    // MARK: - The signature is the gate

    /// With the app's real requirement in place, a perfectly healthy download
    /// that is not signed by APPideas and notarized does not get installed.
    /// This is the default configuration — nothing is injected but the
    /// session and the scratch destination.
    func testTheDefaultRequirementRefusesABundleThatIsNotAnAPPideasRelease() async throws {
        let zip = try releaseZip()
        serve(zip)
        let strict = UpdateInstaller(session: mockSession(), destination: installed)
        XCTAssertEqual(strict.requirement, CodeSignature.releaseRequirement)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip, sha256: UpdateFixtures.sha256(zip)),
                                 installer: strict) {
            if case .signature = $0 { return true } else { return false }
        }
        XCTAssertEqual(requests, 1)
    }

    func testRefusesAnUnsignedBundle() async throws {
        let zip = try releaseZip(sign: false)
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip)) {
            if case .signature = $0 { return true } else { return false }
        }
    }

    /// Tampered after signing, then zipped: the checksum matches (it is the
    /// checksum of the tampered zip, as an attacker's feed would report) and
    /// the size matches. Only the signature can catch this, and it does.
    func testRefusesABundleTamperedAfterSigningEvenWhenTheChecksumMatches() async throws {
        let build = dir.appendingPathComponent("tampered", isDirectory: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let app = try UpdateFixtures.makeApp(in: build, version: "2.0.0", marker: "new")
        try Data("evil".utf8).write(to: app.appendingPathComponent("Contents/Resources/marker.txt"))
        let zip = try UpdateFixtures.zip(app, to: build.appendingPathComponent("Tokes.zip"))
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip, sha256: UpdateFixtures.sha256(zip))) {
            if case .signature = $0 { return true } else { return false }
        }
    }

    // MARK: - Version checks

    func testRefusesABundleWhoseVersionIsNotTheOneAnnounced() async throws {
        let zip = try releaseZip(version: "1.5.0")
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip)) {
            $0 == .wrongVersion(expected: "2.0.0", found: "1.5.0")
        }
    }

    /// A genuine, verified, *older* release is still refused: replaying an
    /// old release at an installed copy is how a fixed bug comes back.
    func testRefusesADowngradeAndASameVersionReinstall() async throws {
        let older = try releaseZip(version: "0.9.0")
        serve(older)
        await assertInstallFails(UpdateFixtures.release("0.9.0", zip: older)) {
            $0 == .notNewer("0.9.0")
        }
        let same = try releaseZip(version: "1.0.0")
        serve(same)
        await assertInstallFails(UpdateFixtures.release("1.0.0", zip: same)) {
            $0 == .notNewer("1.0.0")
        }
    }

    // MARK: - Download integrity

    func testRefusesADownloadOfTheWrongSize() async throws {
        let zip = try releaseZip()
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip, size: zip.count + 1)) {
            if case .corrupt = $0 { return true } else { return false }
        }
    }

    func testRefusesADownloadWhoseChecksumDoesNotMatch() async throws {
        let zip = try releaseZip()
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip,
                                                        sha256: String(repeating: "0", count: 64))) {
            $0 == .corrupt("checksum mismatch")
        }
    }

    func testPayloadChecks() throws {
        let data = Data("payload".utf8)
        let sum = UpdateFixtures.sha256(data)
        XCTAssertNoThrow(try UpdateInstaller.checkPayload(data, size: 7, sha256: sum, maximumSize: 100))
        // Uppercase hex is the same digest; no reported size or digest skips that check.
        XCTAssertNoThrow(try UpdateInstaller.checkPayload(data, size: 0, sha256: sum.uppercased(),
                                                          maximumSize: 100))
        XCTAssertNoThrow(try UpdateInstaller.checkPayload(data, size: 7, sha256: nil, maximumSize: 7))
        XCTAssertThrowsError(try UpdateInstaller.checkPayload(Data(), size: 0, sha256: nil, maximumSize: 100))
        XCTAssertThrowsError(try UpdateInstaller.checkPayload(data, size: 7, sha256: nil, maximumSize: 6))
        XCTAssertThrowsError(try UpdateInstaller.checkPayload(data, size: 8, sha256: nil, maximumSize: 100))
    }

    func testAFailedDownloadInstallsNothing() async throws {
        serve(Data("Not Found".utf8), status: 404)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: Data("Not Found".utf8))) {
            $0 == .download("HTTP 404")
        }
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: Data([1]))) {
            if case .download = $0 { return true } else { return false }
        }
    }

    /// A release whose download is not under the repository's releases is
    /// refused before a single byte is requested.
    func testNeverFetchesFromOutsideTheRepositorysReleases() async throws {
        let zip = try releaseZip()
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip,
                                                        url: "https://evil.example/Tokes-2.0.0.zip")) {
            if case .download = $0 { return true } else { return false }
        }
        XCTAssertEqual(requests, 0)
    }

    // MARK: - Archive shape

    func testRefusesSomethingThatIsNotAZip() async {
        let junk = Data("this is not a zip archive".utf8)
        serve(junk)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: junk)) {
            if case .unpack = $0 { return true } else { return false }
        }
    }

    func testRefusesAZipWithoutTokesAppAtItsTopLevel() async throws {
        let build = dir.appendingPathComponent("misnamed", isDirectory: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let app = try UpdateFixtures.makeApp(in: build, version: "2.0.0", marker: "new",
                                             name: "Other.app")
        let zip = try UpdateFixtures.zip(app, to: build.appendingPathComponent("Other.zip"))
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip)) {
            if case .unpack = $0 { return true } else { return false }
        }
    }

    /// `Tokes.app` as a symlink to a validly signed bundle elsewhere in the
    /// archive would pass a signature check that follows links, and then the
    /// *link* would be what gets installed.
    func testRefusesAZipWhereTokesAppIsASymlink() async throws {
        let build = dir.appendingPathComponent("linked", isDirectory: true)
        let payload = build.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        try UpdateFixtures.makeApp(in: payload, version: "2.0.0", marker: "new", name: "Real.app")
        try FileManager.default.createSymbolicLink(
            atPath: payload.appendingPathComponent("Tokes.app").path, withDestinationPath: "Real.app")
        let zipURL = build.appendingPathComponent("linked.zip")
        // No --keepParent: the payload's contents sit at the archive's top level.
        try UpdateFixtures.run("/usr/bin/ditto", ["-c", "-k", payload.path, zipURL.path])
        let zip = try Data(contentsOf: zipURL)
        serve(zip)
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip)) {
            if case .unpack = $0 { return true } else { return false }
        }
    }

    // MARK: - Where an update can land

    func testLocationRules() {
        let app = URL(fileURLWithPath: "/Applications/Tokes.app")
        XCTAssertNoThrow(try UpdateInstaller.checkLocation(app, isWritable: { _ in true }))

        var asked: [String] = []
        XCTAssertThrowsError(try UpdateInstaller.checkLocation(app, isWritable: { asked.append($0); return false })) {
            guard case .location(let message) = $0 as? UpdateError else { return XCTFail("\($0)") }
            XCTAssertTrue(message.contains("/Applications"))
        }
        // It is the *folder* that must be writable — replacing a bundle is a
        // rename in its parent.
        XCTAssertEqual(asked, ["/Applications"])

        let translocated = URL(fileURLWithPath:
            "/private/var/folders/ab/cd/T/AppTranslocation/0A1B2C3D/d/Tokes.app")
        XCTAssertTrue(UpdateInstaller.isTranslocated(translocated))
        XCTAssertFalse(UpdateInstaller.isTranslocated(app))
        XCTAssertThrowsError(try UpdateInstaller.checkLocation(translocated, isWritable: { _ in true })) {
            guard case .location(let message) = $0 as? UpdateError else { return XCTFail("\($0)") }
            XCTAssertTrue(message.contains("Applications folder"))
        }

        // An unbundled binary (swift run, the test runner) has nothing to swap.
        XCTAssertThrowsError(try UpdateInstaller.checkLocation(
            URL(fileURLWithPath: "/usr/local/bin"), isWritable: { _ in true }))
    }

    /// A copy that cannot be replaced is found out before the download, not
    /// after it.
    func testAnUnreplaceableCopyIsRefusedBeforeAnythingIsDownloaded() async throws {
        let zip = try releaseZip()
        serve(zip)
        let folder = installed.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        await assertInstallFails(UpdateFixtures.release("2.0.0", zip: zip)) {
            if case .location = $0 { return true } else { return false }
        }
        XCTAssertEqual(requests, 0)
    }

    // MARK: - The swap

    func testSwapPutsTheOldCopyBackWhenTheNewOneCannotBeMovedIn() throws {
        let parking = dir.appendingPathComponent("parking", isDirectory: true)
        try FileManager.default.createDirectory(at: parking, withIntermediateDirectories: true)
        let missing = dir.appendingPathComponent("never-existed/Tokes.app")

        XCTAssertThrowsError(try UpdateInstaller.swap(missing, into: installed, parking: parking)) {
            guard case .install = $0 as? UpdateError else { return XCTFail("\($0)") }
        }
        assertUntouched()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parking.path), [])
    }

    func testSwapReplacesTheBundleAndParksTheOldOne() throws {
        let parking = dir.appendingPathComponent("parking", isDirectory: true)
        let staged = dir.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: parking, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        let candidate = try UpdateFixtures.makeApp(in: staged, version: "2.0.0", marker: "new")

        try UpdateInstaller.swap(candidate, into: installed, parking: parking)

        XCTAssertEqual(UpdateFixtures.marker(of: installed), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: candidate.path))
        let parked = try FileManager.default.contentsOfDirectory(at: parking, includingPropertiesForKeys: nil)
        XCTAssertEqual(parked.count, 1)
        XCTAssertEqual(parked.first.flatMap(UpdateFixtures.marker(of:)), "old")
    }
}

final class RelauncherTests: XCTestCase {
    /// The pid and the path travel as arguments. Spliced into the script, a
    /// bundle path containing a quote would become shell.
    func testThePathAndPidAreArgumentsNotScriptText() {
        let app = URL(fileURLWithPath: "/Applications/My \"Tools\"; rm -rf ~/Tokes.app")
        let arguments = Relauncher.arguments(app: app, pid: 4242)
        XCTAssertEqual(arguments.count, 5)
        XCTAssertEqual(arguments[0], "-c")
        XCTAssertEqual(arguments[1], Relauncher.script)
        XCTAssertEqual(arguments[3], "4242")
        XCTAssertEqual(arguments[4], app.path)
        XCTAssertFalse(Relauncher.script.contains("4242"))
        XCTAssertFalse(Relauncher.script.contains("Tools"))
        XCTAssertTrue(Relauncher.script.contains("exec /usr/bin/open -n \"$2\""))
    }

    /// Runs the real script with `open` and `kill`/`sleep` left as they are
    /// but the target swapped for a file that records the call: the helper
    /// must wait for the watched process to exit, and only then act.
    func testTheScriptWaitsForTheProcessToExitBeforeOpening() throws {
        let dir = TestFixtures.tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let opened = dir.appendingPathComponent("opened.txt")
        // Same script, with `open -n` replaced by something observable.
        let script = Relauncher.script.replacingOccurrences(
            of: "exec /usr/bin/open -n \"$2\"", with: "/bin/echo \"$2\" > \"$3\"")
        XCTAssertNotEqual(script, Relauncher.script)

        let watched = Process()
        watched.executableURL = URL(fileURLWithPath: "/bin/sleep")
        watched.arguments = ["30"]
        try watched.run()

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "tokes-relaunch", String(watched.processIdentifier),
                            "/Applications/Tokes App.app", opened.path]
        try helper.run()

        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(helper.isRunning, "the helper acted while the old process was alive")
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.path))

        watched.terminate()
        watched.waitUntilExit()
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: opened, encoding: .utf8), "/Applications/Tokes App.app\n")
    }
}
