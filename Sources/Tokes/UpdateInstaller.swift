import CryptoKit
import Foundation
import Security

/// The trust decision for an update: is this bundle a Tokes release?
///
/// This — not the feed, not TLS, not a checksum — is what makes a download
/// safe to install. Whatever serves the zip, the bundle inside is installed
/// only if Apple's code-signing machinery agrees it satisfies
/// `releaseRequirement`.
enum CodeSignature {
    /// The Apple Developer team every Tokes release is signed by. It is the
    /// same value the designated requirement of a `release.sh --dist` build
    /// carries (`codesign -d -r- Tokes.app`).
    static let teamID = "636YZVZ34J"
    static let bundleIdentifier = "com.appideas.tokes"

    /// What a bundle must prove before it replaces this one: Apple-rooted
    /// chain, the Developer ID intermediate and leaf markers, this team, this
    /// bundle id, and an Apple notarization ticket. Hardcoded rather than
    /// derived from the running copy so that an ad-hoc development build holds
    /// updates to the same bar as a release.
    ///
    /// `notarized` is satisfied offline by the ticket `release.sh --dist`
    /// staples to the bundle; `cask.sh` already refuses to publish a zip
    /// without one.
    static let releaseRequirement = "anchor apple generic"
        + " and identifier \"\(bundleIdentifier)\""
        + " and certificate leaf[subject.OU] = \"\(teamID)\""
        + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        + " and notarized"

    /// Throws unless the bundle at `url` is intact — every architecture, every
    /// sealed resource — and satisfies `requirement`.
    static func verify(_ url: URL, requirement: String) throws {
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else {
            throw UpdateError.signature(message(for: status))
        }
        var parsed: SecRequirement?
        status = SecRequirementCreateWithString(requirement as CFString, [], &parsed)
        guard status == errSecSuccess, let parsed else {
            throw UpdateError.signature("unreadable requirement")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate
            | kSecCSCheckNestedCode)
        status = SecStaticCodeCheckValidityWithErrors(code, flags, parsed, nil)
        guard status == errSecSuccess else {
            throw UpdateError.signature(message(for: status))
        }
    }

    private static func message(for status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "code-signing error \(status)"
    }
}

/// Downloads a release and puts it where this copy of Tokes is.
protocol UpdateInstalling {
    /// Installs `release` over the current bundle and returns the bundle's
    /// location. Throws — leaving the current bundle exactly as it was —
    /// unless the download is a verified Tokes release newer than `current`.
    func install(_ release: ReleaseInfo, replacing current: AppVersion) async throws -> URL
}

/// The real installer: download, check, unpack, verify the signature, swap.
///
/// Order matters and nothing is skipped: the running bundle is not touched
/// until the replacement has been proven, on disk, in the place it will be
/// renamed from.
struct UpdateInstaller: UpdateInstalling {
    /// Session used for the download; injectable for tests.
    var session: URLSession = .shared
    /// The bundle to replace. The real one is wherever this process runs from,
    /// so an update lands in /Applications for a cask install and beside the
    /// build for a development copy.
    var destination: URL = Bundle.main.bundleURL
    /// What the downloaded bundle must satisfy. Tests substitute a requirement
    /// an ad-hoc fixture can meet; the app never does.
    var requirement: String = CodeSignature.releaseRequirement
    /// Largest download accepted. A release is under 3 MB; this only bounds
    /// what a wrong answer can make Tokes hold in memory.
    var maximumSize = 200 * 1024 * 1024

    /// The bundle name inside every release zip (`ditto --keepParent`).
    static let bundleName = "Tokes.app"

    func install(_ release: ReleaseInfo, replacing current: AppVersion) async throws -> URL {
        try Self.checkLocation(destination)
        guard GitHubReleaseClient.isReleaseDownload(release.downloadURL) else {
            throw UpdateError.download("unexpected download address")
        }
        let archive = try await download(release)

        let fileManager = FileManager.default
        let staging: URL
        do {
            // On the destination's own volume, so the swap below is a rename.
            staging = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                          appropriateFor: destination, create: true)
        } catch {
            throw UpdateError.install(error.localizedDescription)
        }
        defer { try? fileManager.removeItem(at: staging) }

        let zip = staging.appendingPathComponent("update.zip")
        let unpacked = staging.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try archive.write(to: zip)
        } catch {
            throw UpdateError.unpack(error.localizedDescription)
        }
        try Self.unzip(zip, into: unpacked)

        let candidate = unpacked.appendingPathComponent(Self.bundleName, isDirectory: true)
        try Self.requireRealDirectory(candidate)
        try CodeSignature.verify(candidate, requirement: requirement)
        try Self.checkVersion(of: candidate, announced: release.version, current: current)
        try Self.swap(candidate, into: destination, parking: staging)
        return destination
    }

    // MARK: - Steps

    /// Fetches the zip and checks it against what the release announced.
    private func download(_ release: ReleaseInfo) async throws -> Data {
        var request = URLRequest(url: release.downloadURL)
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Tokes/1.0", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateError.download(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.download("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try Self.checkPayload(data, size: release.size, sha256: release.sha256,
                              maximumSize: maximumSize)
        return data
    }

    /// Transport integrity: the byte count and, when GitHub reported one, the
    /// digest. Neither is the trust decision — see `CodeSignature`.
    static func checkPayload(_ data: Data, size: Int, sha256: String?, maximumSize: Int) throws {
        guard !data.isEmpty, data.count <= maximumSize else {
            throw UpdateError.corrupt("\(data.count) bytes")
        }
        if size > 0, data.count != size {
            throw UpdateError.corrupt("expected \(size) bytes, received \(data.count)")
        }
        if let sha256 {
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard actual == sha256.lowercased() else {
                throw UpdateError.corrupt("checksum mismatch")
            }
        }
    }

    /// Where an update can be installed. Refuses up front, before any
    /// download, the three places a swap cannot work.
    static func checkLocation(_ destination: URL,
                              isWritable: (String) -> Bool = FileManager.default.isWritableFile(atPath:)) throws {
        guard destination.pathExtension == "app" else {
            throw UpdateError.location("This copy of Tokes isn't running from an app bundle, so it can't update itself.")
        }
        if isTranslocated(destination) {
            throw UpdateError.location("Tokes is running from a temporary read-only location. Move Tokes "
                + "to your Applications folder, open it from there, and check for updates again.")
        }
        let folder = destination.deletingLastPathComponent()
        guard isWritable(folder.path) else {
            throw UpdateError.location("Tokes can't update itself here: your account isn't allowed to "
                + "change \(folder.path). Ask an administrator to install the update, or move Tokes "
                + "to a folder you own.")
        }
    }

    /// Gatekeeper's app translocation runs a quarantined, never-moved app from
    /// a randomized read-only mount; nothing there can be replaced.
    static func isTranslocated(_ url: URL) -> Bool {
        url.path.contains("/AppTranslocation/")
    }

    /// Unpacks with `ditto`, the tool that made the zip (`release.sh`), so
    /// symlinks and extended attributes come back as they were signed.
    static func unzip(_ zip: URL, into directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, directory.path]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            throw UpdateError.unpack(error.localizedDescription)
        }
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw UpdateError.unpack(detail.isEmpty ? "not a zip archive" : String(detail.suffix(160)))
        }
    }

    /// The zip must hold a real `Tokes.app` directory at its top level. A
    /// symlink there would have the signature check follow it somewhere else
    /// and then install the link.
    static func requireRealDirectory(_ url: URL) throws {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else {
            throw UpdateError.unpack("the download does not contain \(bundleName)")
        }
    }

    /// The bundle must be the version the release announced, and newer than
    /// the one running — a verified but older release is still a downgrade.
    static func checkVersion(of bundle: URL, announced: AppVersion, current: AppVersion) throws {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let info = (try? Data(contentsOf: plist)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        let found = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        guard let version = AppVersion(found), version == announced else {
            throw UpdateError.wrongVersion(expected: announced.description, found: found)
        }
        guard version > current else {
            throw UpdateError.notNewer(version.description)
        }
    }

    /// Replaces `destination` with `candidate` by two renames, putting the old
    /// bundle back if the second one fails. Plain renames on purpose:
    /// `replaceItemAt` copies the old item's extended attributes onto the new
    /// one (measured: a custom xattr on the old bundle survived the swap), and
    /// what lands here should carry what was signed and verified and nothing
    /// inherited from the copy it replaces.
    static func swap(_ candidate: URL, into destination: URL, parking: URL) throws {
        let fileManager = FileManager.default
        let parked = parking.appendingPathComponent("replaced-\(UUID().uuidString).app")
        do {
            try fileManager.moveItem(at: destination, to: parked)
        } catch {
            throw UpdateError.install(error.localizedDescription)
        }
        do {
            try fileManager.moveItem(at: candidate, to: destination)
        } catch {
            try? fileManager.moveItem(at: parked, to: destination)
            throw UpdateError.install(error.localizedDescription)
        }
    }
}

/// Starts the freshly installed copy once this process has gone.
enum Relauncher {
    /// Waits (up to 30 s) for `pid` to exit, then opens `app`. If the old
    /// process never exits it does nothing, rather than start a second copy
    /// beside it. `-n` because the bundle at this path was just replaced:
    /// without it LaunchServices can answer by activating some other running
    /// copy with the same bundle id instead of launching this one.
    static let script = """
        n=0
        while /bin/kill -0 "$1" 2>/dev/null; do
            n=$((n + 1))
            [ "$n" -gt 150 ] && exit 1
            /bin/sleep 0.2
        done
        exec /usr/bin/open -n "$2"
        """

    /// The detached helper's invocation. The pid and path are positional
    /// arguments, never spliced into the script, so a path with a quote or a
    /// space in it is just a path.
    static func arguments(app: URL, pid: Int32) -> [String] {
        ["-c", script, "tokes-relaunch", String(pid), app.path]
    }

    static func relaunch(_ app: URL, afterExitOf pid: Int32 = ProcessInfo.processInfo.processIdentifier) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments(app: app, pid: pid)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
