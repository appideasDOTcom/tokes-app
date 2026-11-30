"""Mutations over the in-app updater (1.6.1). Each breaks one check that a
user's safety or the update flow depends on; scripts/mutation-pass.py expects
a test to go red for every one. First run 2026-11-30: 51 of 51 red.

When a mutation goes STALE the source it names was edited - re-point it at the
new text rather than deleting it; the check it guards presumably still exists.
"""

FILTER = "(AppVersion|GitHubReleaseClient|CodeSignature|UpdateInstaller|Relauncher|UpdateModel|UpdateView)Tests"

I = "Sources/Tokes/UpdateInstaller.swift"
C = "Sources/Tokes/UpdateChecker.swift"
M = "Sources/Tokes/UpdateModel.swift"
V = "Sources/Tokes/Views/UpdateSection.swift"
S = "Sources/Tokes/Views/SettingsView.swift"
P = "Sources/Tokes/Views/PopoverView.swift"

HOSTED = 'url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix(downloadPrefix)'
FINAL = "guard decoded.draft != true, decoded.prerelease != true else"


def one(name, path, old, new):
    return (name, path, [(old, new)])


MUTATIONS = [
    # --- the installer: what gets onto the user's disk ---------------------
    one("installer skips the signature check", I,
        "        try CodeSignature.verify(candidate, requirement: requirement)\n",
        "        _ = requirement\n"),
    one("installer skips the version check", I,
        "        try Self.checkVersion(of: candidate, announced: release.version, current: current)\n", ""),
    one("installer allows a same-version reinstall", I,
        "guard version > current else", "guard version >= current else"),
    one("installer ignores the announced version", I,
        "guard let version = AppVersion(found), version == announced else",
        "guard let version = AppVersion(found) else"),
    one("installer accepts a symlinked Tokes.app", I,
        "        try Self.requireRealDirectory(candidate)\n", ""),
    one("installer skips the location check", I,
        "        try Self.checkLocation(destination)\n", ""),
    one("installer fetches from any host", I,
        "guard GitHubReleaseClient.isReleaseDownload(release.downloadURL) else",
        "guard release.downloadURL.scheme != nil else"),
    one("payload size not compared", I,
        "if size > 0, data.count != size {", "if size > 0, data.count != size, false {"),
    one("payload checksum not compared", I,
        "guard actual == sha256.lowercased() else", "guard !actual.isEmpty else"),
    one("payload maximum ignored", I,
        "guard !data.isEmpty, data.count <= maximumSize else", "guard !data.isEmpty else"),
    one("swap does not roll back", I,
        "            try? fileManager.moveItem(at: parked, to: destination)\n", ""),
    one("verify ignores the requirement", I,
        "SecStaticCodeCheckValidityWithErrors(code, flags, parsed, nil)",
        "SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil)"),
    one("requirement drops notarized", I,
        '        + " and notarized"\n', '        + ""\n'),
    one("requirement drops the team", I,
        '        + " and certificate leaf[subject.OU] = \\"\\(teamID)\\""\n', ""),
    one("translocation not detected", I,
        'url.path.contains("/AppTranslocation/")', "false"),
    one("unwritable folder not detected", I,
        "guard isWritable(folder.path) else", "guard isWritable(folder.path) || true else"),
    one("relauncher does not wait for the old process", I,
        'while /bin/kill -0 "$1" 2>/dev/null; do', "while false; do"),

    # --- the feed: what counts as a release --------------------------------
    one("download host not checked", C, HOSTED,
        'url.scheme == "https" && url.path.hasPrefix(downloadPrefix)'),
    one("download scheme not checked", C, HOSTED,
        'url.host == "github.com" && url.path.hasPrefix(downloadPrefix)'),
    one("download repository not checked", C, HOSTED,
        'url.scheme == "https" && url.host == "github.com"'),
    one("pre-release accepted", C, FINAL, "guard decoded.draft != true else"),
    one("draft accepted", C, FINAL, "guard decoded.prerelease != true else"),
    one("tag without v accepted", C,
        'guard let version = AppVersion(decoded.tag_name), decoded.tag_name.hasPrefix("v") else',
        "guard let version = AppVersion(decoded.tag_name) else"),
    one("any 403 is called rate limiting", C,
        'status == 429 || (status == 403 && remaining == "0")', "status == 429 || status == 403"),
    one("version comparison reversed", C,
        "if left != right { return left < right }", "if left != right { return left > right }"),
    one("cache policy dropped from the check", C,
        "        // \"Check for Updates\" has to mean it: GitHub marks this answer\n"
        "        // cacheable for a minute, and a cached \"nothing new\" would be a lie.\n"
        "        request.cachePolicy = .reloadIgnoringLocalCacheData\n",
        ""),
    one("off-GitHub page link accepted", C,
        "flatMap { isGitHubPage($0) ? $0 : nil }", "flatMap { $0 }"),

    # --- the model: when it asks, and that it never installs unasked -------
    one("retry floor removed", M,
        "now.timeIntervalSince(lastAttempt) < retryFloor {", "now.timeIntervalSince(lastAttempt) < 0 {"),
    one("launch check removed", M, "        if firstThisLaunch { return true }\n", ""),
    one("daily interval ignored", M,
        "return now.timeIntervalSince(lastSuccess) >= checkInterval", "return true"),
    one("disabled setting ignored", M, "        guard enabled else { return false }\n", ""),
    one("a future timestamp parks checking", M,
        "if let lastAttempt, lastAttempt <= now, now", "if let lastAttempt, now"),
    one("automatic failure reported to the user", M,
        "            if reportingFailure {", "            if reportingFailure || true {"),
    one("same version offered as an update", M,
        "        return latest > current\n", "        return latest >= current\n"),
    one("double check allowed", M,
        "        guard task == nil else { return }\n        checkedThisLaunch = true",
        "        checkedThisLaunch = true"),
    one("double install allowed", M,
        "guard task == nil, let release = available, let current = currentVersion else { return }",
        "guard let release = available, let current = currentVersion else { return }"),
    one("quits without starting the relauncher", M,
        "            try relaunch(installed)\n", "            if false { try relaunch(installed) }\n"),
    one("quits even though the relauncher failed", M,
        "            available = nil\n"
        "            phase = .failed(\"Tokes \\(release.version) is installed, but Tokes couldn't restart \"\n"
        "                + \"itself. Quit Tokes and open it again to finish.\")\n"
        "            return\n",
        "            available = nil\n"),
    one("failed install drops the offer", M,
        "            phase = .failed(error.localizedDescription)\n            return\n        }\n        DebugLog",
        "            phase = .failed(error.localizedDescription)\n            available = nil\n            return\n        }\n        DebugLog"),
    one("attempt time not recorded", M,
        "        defaults.set(now().timeIntervalSince1970, forKey: SettingsKeys.lastUpdateCheckAttempt)\n", ""),
    one("answer time not recorded", M,
        "            defaults.set(now().timeIntervalSince1970, forKey: SettingsKeys.lastUpdateCheck)\n", ""),
    one("up to date keeps a stale offer", M,
        "                available = nil\n                phase = .upToDate", "                phase = .upToDate"),
    one("install offered while busy", M,
        "        case .checking, .installing, .relaunching: return false\n"
        "        case .idle, .upToDate, .available, .failed: return true\n"
        "        }\n    }\n\n    /// Whether a check or an install is running",
        "        default: return true\n        }\n    }\n\n    /// Whether a check or an install is running"),

    # --- the views: that the buttons reach the model -----------------------
    one("Install button checks instead of installing", V,
        'Button("Install and Relaunch") { model.installAndRelaunch() }',
        'Button("Install and Relaunch") { model.checkNow() }'),
    one("Check button not disabled while busy", V,
        "                    .disabled(UpdateModel.isBusy(model.phase))\n", ""),
    one("turning the toggle on does not check", V,
        "if enabled { model.checkIfDue() }", "if !enabled { model.checkIfDue() }"),
    one("What's New link goes elsewhere", V,
        "Link(\"What's New\", destination: release.pageURL)",
        "Link(\"What's New\", destination: GitHubReleaseClient.releasesPage)"),
    one("Settings ignores the model it was given", S,
        "UpdateSection(model: updates)", "UpdateSection(model: UpdateModel())"),
    ("Updates section moved back to the bottom of Settings", S, [
        ("            UpdateSection(model: updates)\n\n", ""),
        ("        }\n        .formStyle(.grouped)",
         "            UpdateSection(model: updates)\n        }\n        .formStyle(.grouped)"),
    ]),
    one("popover banner button does nothing", P,
        'Button("Update…", action: onSettings)', 'Button("Update…", action: {})'),
    one("popover banner never shown", P,
        "if let update = UpdateModel.bannerText(available: updates.available) {",
        "if let update = UpdateModel.bannerText(available: nil) {"),
]
