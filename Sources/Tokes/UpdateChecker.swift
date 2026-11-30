import Foundation

/// A dotted numeric version — `1.6.0`, or a release tag's `v1.6.0`.
///
/// Compared numerically component by component, so `1.10.0` is newer than
/// `1.9.0` and `1.6` equals `1.6.0`. Anything that is not purely dotted digits
/// fails to parse: a tag such as `build-19` must read as "not a release", never
/// as some version that happens to sort high.
struct AppVersion: Comparable, Hashable, CustomStringConvertible {
    /// Numeric components with trailing zeros dropped, so equality and hashing
    /// agree with the ordering.
    private let components: [Int]
    /// The version as written, without a leading `v`.
    let description: String

    init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 9, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(part) else { return nil }
            numbers.append(number)
        }
        while numbers.count > 1, numbers.last == 0 { numbers.removeLast() }
        components = numbers
        description = text
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        lhs.components == rhs.components
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(components)
    }

    /// The version of the bundle this process is running from, or nil when
    /// there is none to read (an unbundled binary, the test runner).
    static var running: AppVersion? {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }
}

/// One published release, reduced to what an update needs.
struct ReleaseInfo: Equatable {
    let version: AppVersion
    /// The notarized zip attached to the release.
    let downloadURL: URL
    /// The zip's size in bytes as GitHub reports it.
    let size: Int
    /// Lowercase hex sha256 of the zip when GitHub reports one. A transport
    /// check only — what makes a download trustworthy is its code signature
    /// (`CodeSignature.releaseRequirement`), not a hash served beside it.
    let sha256: String?
    /// The release's page, for a "What's New" link.
    let pageURL: URL
}

/// Everything that can stop an update, with the line the user reads.
enum UpdateError: LocalizedError, Equatable {
    case network(String)
    case rateLimited
    case http(Int)
    case malformed(String)
    case noDownload(String)
    case download(String)
    case corrupt(String)
    case unpack(String)
    case signature(String)
    case wrongVersion(expected: String, found: String)
    case notNewer(String)
    case location(String)
    case install(String)

    var errorDescription: String? {
        switch self {
        case .network(let detail):
            return "Couldn't reach GitHub to check for updates (\(detail))."
        case .rateLimited:
            return "GitHub is limiting update checks from this network right now. Try again in a little while."
        case .http(let code):
            return "GitHub answered the update check with HTTP \(code)."
        case .malformed(let detail):
            return "Couldn't read the latest release from GitHub (\(detail))."
        case .noDownload(let version):
            return "Tokes \(version) is announced, but its download isn't available yet. Try again later."
        case .download(let detail):
            return "The update couldn't be downloaded (\(detail))."
        case .corrupt(let detail):
            return "The update download was incomplete or damaged (\(detail)). Nothing was installed."
        case .unpack(let detail):
            return "The update couldn't be unpacked (\(detail)). Nothing was installed."
        case .signature(let detail):
            return "The update didn't pass verification: it is not a Tokes release signed by "
                + "APPideas and notarized by Apple (\(detail)). Nothing was installed."
        case .wrongVersion(let expected, let found):
            return "The update download contains Tokes \(found), not \(expected). Nothing was installed."
        case .notNewer(let version):
            return "The update download (Tokes \(version)) is not newer than this copy. Nothing was installed."
        case .location(let detail):
            return detail
        case .install(let detail):
            return "The update couldn't be installed (\(detail)). This copy of Tokes is unchanged."
        }
    }
}

/// Answers "what is the newest published Tokes?".
protocol UpdateChecking {
    func latestRelease() async throws -> ReleaseInfo
}

/// Reads the newest release from the public GitHub repository.
///
/// The feed is GitHub's own "latest release" answer — the newest release that
/// is neither a draft nor a pre-release — so publishing with
/// `scripts/publish.sh` is all it takes to offer an update, and the leftover
/// `build-N` pre-releases can never be offered. The request is anonymous: no
/// token, no cookie, and nothing identifying the user or the version they run.
struct GitHubReleaseClient: UpdateChecking {
    static let repository = "appideasDOTcom/tokes-app"
    static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// Every release download lives under this prefix. An asset URL that does
    /// not is refused before anything is fetched.
    static let downloadPrefix = "/\(repository)/releases/download/"
    static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!

    /// Session used for the request; injectable for tests.
    var session: URLSession = .shared

    func latestRelease() async throws -> ReleaseInfo {
        var request = URLRequest(url: Self.endpoint)
        request.timeoutInterval = 15
        // "Check for Updates" has to mean it: GitHub marks this answer
        // cacheable for a minute, and a cached "nothing new" would be a lie.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Tokes/1.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw UpdateError.http(0) }
        if Self.isRateLimited(status: http.statusCode,
                              remaining: http.value(forHTTPHeaderField: "x-ratelimit-remaining")) {
            throw UpdateError.rateLimited
        }
        guard http.statusCode == 200 else { throw UpdateError.http(http.statusCode) }
        return try Self.release(from: data)
    }

    /// GitHub signals an exhausted anonymous quota (60 requests an hour per
    /// address) as 429, or as 403 with no requests remaining. A 403 with quota
    /// left is something else and is reported as itself.
    static func isRateLimited(status: Int, remaining: String?) -> Bool {
        status == 429 || (status == 403 && remaining == "0")
    }

    /// Decodes a "latest release" body, refusing anything that is not a
    /// finished Tokes release with its zip attached under the repository's own
    /// download path.
    static func release(from data: Data) throws -> ReleaseInfo {
        let decoded: APIRelease
        do {
            decoded = try JSONDecoder().decode(APIRelease.self, from: data)
        } catch {
            throw UpdateError.malformed("unexpected response")
        }
        guard decoded.draft != true, decoded.prerelease != true else {
            throw UpdateError.malformed("the latest release is not final")
        }
        guard let version = AppVersion(decoded.tag_name), decoded.tag_name.hasPrefix("v") else {
            throw UpdateError.malformed("tag \(decoded.tag_name.prefix(40)) is not a version")
        }
        let assetName = "Tokes-\(version).zip"
        guard let asset = decoded.assets?.first(where: { $0.name == assetName }) else {
            throw UpdateError.noDownload(version.description)
        }
        guard let url = URL(string: asset.browser_download_url), isReleaseDownload(url) else {
            throw UpdateError.malformed("the download is not hosted with the release")
        }
        let page = decoded.html_url.flatMap(URL.init(string:)).flatMap { isGitHubPage($0) ? $0 : nil }
        return ReleaseInfo(version: version, downloadURL: url, size: asset.size ?? 0,
                           sha256: sha256(fromDigest: asset.digest), pageURL: page ?? releasesPage)
    }

    /// Whether `url` is an https download under this repository's releases.
    static func isReleaseDownload(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix(downloadPrefix)
    }

    private static func isGitHubPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com"
    }

    /// Pulls the hex out of GitHub's `sha256:<hex>` asset digest; nil for any
    /// other shape, in which case the size check and the signature stand alone.
    static func sha256(fromDigest digest: String?) -> String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let hex = digest.dropFirst("sha256:".count).lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    private struct APIRelease: Decodable {
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
        let html_url: String?
        let assets: [APIAsset]?
    }

    private struct APIAsset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int?
        let digest: String?
    }
}
