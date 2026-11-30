import SwiftUI

/// The Settings "Updates" section: the running version, Check for Updates,
/// what the check found, Install and Relaunch when there is something to
/// install, and the automatic-check toggle.
///
/// Every decision about what is shown lives in `UpdateModel`'s static helpers;
/// this only lays them out and forwards the two button presses.
struct UpdateSection: View {
    @ObservedObject var model: UpdateModel
    @AppStorage(SettingsKeys.automaticUpdateChecks) private var automaticChecks = true

    var body: some View {
        Section("Updates") {
            HStack(spacing: 8) {
                Text(Self.versionLabel(model.currentVersion))
                Spacer()
                Button("Check for Updates") { model.checkNow() }
                    .disabled(UpdateModel.isBusy(model.phase))
            }

            if let status = UpdateModel.statusLine(phase: model.phase, available: model.available) {
                Text(status.text)
                    .font(.caption)
                    .foregroundStyle(status.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if UpdateModel.offersInstall(phase: model.phase, available: model.available),
               let release = model.available {
                HStack(spacing: 12) {
                    Button("Install and Relaunch") { model.installAndRelaunch() }
                    Link("What's New", destination: release.pageURL)
                        .font(.caption)
                }
            }

            Toggle("Check for updates automatically", isOn: $automaticChecks)
                .onChange(of: automaticChecks) { _, enabled in
                    // Turning it on should not mean "starting tomorrow".
                    if enabled { model.checkIfDue() }
                }
        }
    }

    /// "Tokes 1.6.1", or "Tokes (development build)" for a copy with no
    /// version to report.
    static func versionLabel(_ version: AppVersion?) -> String {
        version.map { "Tokes \($0)" } ?? "Tokes (development build)"
    }
}
