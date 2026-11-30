"""Mutations over "opening the popover never polls" (1.6.2). The popover opens
on a 0.15 s hover dwell, so a poll on the way up turns ordinary menu bar use
into off-schedule requests against a rate-limited endpoint; the operator ruled
on 2026-11-30 that only the refresh button polls off schedule. Each mutation
puts one shape of the old behaviour back, or breaks the button that replaced
it, and scripts/mutation-pass.py expects a test to go red for every one.

When a mutation goes STALE the source it names was edited - re-point it at the
new text rather than deleting it; the check it guards presumably still exists.
"""

FILTER = "StatusItemControllerLiveTests"

C = "Sources/Tokes/StatusItemController.swift"

SHOW = '        DebugLog.log("Tokes: showing popover")\n'


def one(name, path, old, new):
    return (name, path, [(old, new)])


MUTATIONS = [
    one("opening the popover polls unconditionally", C,
        SHOW, SHOW + "        poller.refreshNow()\n"),
    one("opening the popover polls when nothing is fetched yet", C,
        SHOW, SHOW + "        if state.snapshot == nil { poller.refreshNow() }\n"),
    one("opening the popover polls on stale data", C,
        SHOW, SHOW + "        if let s = state.snapshot, Date().timeIntervalSince(s.fetchedAt) > 30 "
                     "{ poller.refreshNow() }\n"),
    one("the popover's refresh button does nothing", C,
        "onRefresh: { [weak self] in self?.poller.refreshNow() },",
        "onRefresh: { },"),
    # The no-poll test's positive control: if hover stopped reaching
    # showPopover, "zero fetches" would pass for the wrong reason.
    one("hover never opens the popover", C,
        "let work = DispatchWorkItem { [weak self] in self?.showPopover() }",
        "let work = DispatchWorkItem { }"),
]
