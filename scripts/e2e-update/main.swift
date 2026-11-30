import AppKit

// The process half of scripts/e2e-update.sh — read that script's header first.
//
// This file is compiled together with every app source except the app's own
// main.swift and installed as the executable of a scratch Tokes.app. It then
// does exactly what the Settings buttons do: `checkNow()`, and (when an update
// is offered) `installAndRelaunch()`, on an `UpdateModel` with production
// wiring — the real GitHub client, the real installer aimed at
// `Bundle.main.bundleURL`, the real code-signature requirement, the real
// relauncher, the real `NSApp.terminate`. Nothing is stubbed. The two closures
// wrapped below only add a log line before calling the original.
//
//   Tokes expect-update     an update must be offered, installed and relaunched
//   Tokes expect-current    the copy must be reported up to date, and left alone

func say(_ message: String) {
    print(message)
    fflush(stdout)
}

let mode = CommandLine.arguments.dropFirst().first ?? "expect-update"
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Never hang a release checklist: a stuck network call ends the run.
DispatchQueue.main.asyncAfter(deadline: .now() + 180) {
    say("FAIL: timed out")
    exit(9)
}

Task { @MainActor in
    let model = UpdateModel()
    let relaunch = model.relaunch
    let terminate = model.terminate
    model.relaunch = { url in
        say("swapped: \(url.path)")
        try relaunch(url)
        say("relauncher started")
    }
    model.terminate = {
        say("terminating")
        terminate()
    }

    say("running: Tokes \(model.currentVersion?.description ?? "unversioned") at \(Bundle.main.bundlePath)")
    model.checkNow()
    await model.settle()
    say("check: \(model.phase)")

    switch mode {
    case "expect-current":
        guard model.phase == .upToDate, model.available == nil else {
            say("FAIL: expected up to date, got \(model.phase)")
            exit(2)
        }
        say("up to date: nothing offered")
        exit(0)

    default:
        guard let release = model.available else {
            say("FAIL: no update offered")
            exit(2)
        }
        say("offered: Tokes \(release.version) from \(release.downloadURL.absoluteString)")
        model.installAndRelaunch()
        await model.settle()
        // A successful install ends inside terminate(); arriving here means
        // it did not.
        say("FAIL: \(model.phase)")
        exit(3)
    }
}

app.run()
