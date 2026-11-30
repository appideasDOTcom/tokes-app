import Foundation
import Security

/// Credential-resolution failures, with user-facing guidance.
enum CredentialError: LocalizedError, Equatable {
    case notFound
    case denied

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "No Claude Code sign-in found. Install Claude Code and sign in to it — "
                + "Tokes reads the usage for that account."
        case .denied:
            return "Keychain access denied. Allow Tokes to read \"Claude Code-credentials\" "
                + "when macOS asks."
        }
    }
}

/// Resolves the OAuth access token used to call the usage endpoint.
///
/// There is exactly one source: the sign-in Claude Code maintains, tried in
/// this order:
///   1. ~/.claude/.credentials.json (no keychain prompt needed when present)
///   2. The "Claude Code-credentials" keychain item via /usr/bin/security
///      (its keychain approval survives rebuilds of an ad-hoc-signed Tokes.app)
///   3. The same keychain item via the Security framework
///
/// Tokes only ever *reads* it. Claude Code refreshes its own token, and a
/// second client refreshing the same chain would rotate it out from under the
/// first — so an expired token is answered with "send Claude Code a prompt",
/// never with a refresh from here.
///
/// The keychain helpers at the bottom are for Tokes' *own* items — the Copilot
/// manual token and the GitHub App token blob — not for Claude.
final class CredentialsProvider {
    /// Keychain service for every item Tokes itself owns.
    static let manualService = "com.appideas.tokes"
    /// Account of the pasted Claude OAuth token that builds through 1.4.x
    /// could store. Nothing reads it any more; `removeLegacyManualToken`
    /// deletes it so a dead credential isn't left sitting in the keychain.
    static let legacyManualAccount = "oauth-token"
    private static let claudeCodeService = "Claude Code-credentials"

    private var cachedToken: String?
    private var cachedExpiry: Date?

    /// Test seam: replaces credential lookup when set — the real lookup reads
    /// the user's actual Claude Code sign-in, which a test must never do.
    var loadTokenOverride: (() throws -> (String, Date?))?

    /// Drops the cached token so the next poll re-reads credentials.
    func invalidate() {
        cachedToken = nil
        cachedExpiry = nil
    }

    /// Returns an OAuth token, cached until 60 s before expiry. Tokens with
    /// unknown expiry are re-read every call so rotations are picked up.
    func accessToken() throws -> String {
        if let token = cachedToken {
            if let expiry = cachedExpiry, expiry.timeIntervalSinceNow > 60 {
                return token
            }
        }
        let (token, expiry) = try (loadTokenOverride ?? Self.loadClaudeCodeToken)()
        cachedToken = token
        cachedExpiry = expiry
        return token
    }

    /// Reads Claude Code's token: credentials file, then security CLI, then
    /// Security framework.
    static func loadClaudeCodeToken() throws -> (String, Date?) {
        if let data = try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")),
           let parsed = parseClaudeCredentials(data) {
            return parsed
        }

        // Prefer the security CLI: its keychain approval sticks to
        // /usr/bin/security, so it survives rebuilds of an ad-hoc-signed app,
        // while a direct SecItemCopyMatching re-prompts after every rebuild.
        if let parsed = securityCLIFallback() {
            return parsed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: claudeCodeService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let parsed = parseClaudeCredentials(data) {
            return parsed
        }
        let denied = status == errSecAuthFailed || status == errSecUserCanceled || status == errSecInteractionNotAllowed
        throw denied ? CredentialError.denied : CredentialError.notFound
    }

    /// Reads the keychain item via /usr/bin/security, whose approval survives rebuilds.
    private static func securityCLIFallback() -> (String, Date?)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", claudeCodeService, "-w"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return parseClaudeCredentials(data)
    }

    /// Extracts the access token and expiry from Claude Code's credentials JSON.
    static func parseClaudeCredentials(_ data: Data) -> (String, Date?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { return nil }
        var expiry: Date?
        if let ms = oauth["expiresAt"] as? Double {
            expiry = Date(timeIntervalSince1970: ms / 1000)
        }
        return (token, expiry)
    }

    // MARK: - Tokes' own keychain items

    /// Reads one of Tokes' own keychain items (see the type's doc comment).
    static func readManualToken(service: String = manualService, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces a stored item; returns whether the save succeeded.
    @discardableResult
    static func saveManualToken(_ token: String, service: String = manualService, account: String) -> Bool {
        deleteManualToken(service: service, account: account)
        guard !token.isEmpty, let data = token.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
        ]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    /// Removes a stored item.
    static func deleteManualToken(service: String = manualService, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Deletes the pasted Claude token an older build may have stored. The
    /// source it fed no longer exists, and an OAuth token nothing reads has
    /// no business staying in the keychain. Idempotent — deleting a missing
    /// item is a no-op. `service` has no default on purpose: a test that
    /// forgot to pass one would delete from the installed app's slot.
    static func removeLegacyManualToken(service: String) {
        deleteManualToken(service: service, account: legacyManualAccount)
    }
}
