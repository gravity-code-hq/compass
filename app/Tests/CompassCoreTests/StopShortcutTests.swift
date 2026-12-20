import Foundation
import Testing
@testable import CompassCore

/// The stop shortcut's model and rules. Nothing is registered with macOS here.
@Suite struct StopShortcutTests {
    let talk = Shortcut.defaultTalk
    let open = Shortcut.defaultOpen

    @Test func theDefaultIsCommandShiftPeriod() {
        let stop = Shortcut.defaultStop
        #expect(stop == Shortcut("shift+cmd+.")!)
        #expect(stop.display == "⇧⌘.")
        #expect(stop.words == "Shift, Command and .")
        #expect(stop.carbonModifiers == 0x0100 | 0x0200)
        #expect(stop.menuKey == ".")
    }

    @Test func theDefaultPassesEveryRuleNextToTheOtherDefaults() {
        #expect(ShortcutRules.conflict(.defaultStop, others: [talk, open]) == nil)
        #expect(StopShortcut.problem(.defaultStop, talk: talk, open: open) == nil)
        #expect(StopShortcut.problem(.defaultStop, talk: SystemShortcuts.fallbackTalk, open: open) == nil)
        // And the other defaults still pass with it set.
        #expect(ShortcutRules.conflict(talk, others: [.defaultStop, open])?.blocking != true)
        #expect(ShortcutRules.conflict(open, others: [talk, .defaultStop]) == nil)
        #expect(CommandBox.openShortcutProblem(open: open, talk: talk, stop: .defaultStop, systemHeld: false) == nil)
    }

    @Test func aStopShortcutCannotBeTheTalkOrOpenShortcut() {
        let asTalk = StopShortcut.problem(talk, talk: talk, open: open)
        #expect(asTalk?.blocking == true)
        #expect(asTalk?.message.contains("already a Compass shortcut") == true)
        #expect(StopShortcut.problem(open, talk: talk, open: open)?.blocking == true)
        let custom = Shortcut("option+cmd+k")!
        #expect(StopShortcut.problem(custom, talk: custom, open: nil)?.blocking == true)
        #expect(StopShortcut.problem(custom, talk: talk, open: nil) == nil)
        // The recorder's own check says the same.
        #expect(!ShortcutRules.allowed(talk, others: [talk, open]))
    }

    @Test func shortcutsMacOSUsesAreRefusedForStopToo() {
        for combo in ["cmd+space", "cmd+tab", "shift+cmd+4", "cmd+q", "cmd+w", "cmd+c", "shift+cmd+/", "control+up"] {
            let s = Shortcut(combo)!
            #expect(StopShortcut.problem(s, talk: talk, open: open)?.blocking == true, "\(combo)")
        }
    }

    @Test func escAndBareKeysAreRefused() {
        let esc = StopShortcut.problem(Shortcut(keyCode: Shortcut.escapeKeyCode, modifiers: [.cmd]), talk: talk, open: open)
        #expect(esc?.message.contains("Esc twice always stops") == true)
        #expect(StopShortcut.problem(Shortcut("shift+.")!, talk: talk, open: open)?.blocking == true)
        #expect(StopShortcut.problem(Shortcut(keyCode: 47, modifiers: []), talk: talk, open: open)?.blocking == true)
        #expect(StopShortcut.problem(Shortcut(keyCode: 105, modifiers: []), talk: talk, open: open) == nil, "F13 alone is fine")
    }

    @Test func aSoftConflictIsNotAProblem() {
        // ⌃⌥Space only warns (input sources, with more than one keyboard): kept, with the note.
        let soft = Shortcut("control+option+space")!
        #expect(ShortcutRules.conflict(soft, others: [talk, open])?.blocking == false)
        #expect(StopShortcut.problem(soft, talk: talk, open: open) == nil)
    }

    @Test func theDefaultIsGivenOnceToAUserWithNoStopShortcut() {
        #expect(StopShortcut.firstDefault(saved: nil, offered: false, talk: talk, open: open) == .defaultStop)
        // Offered before: a user who removed it keeps none.
        #expect(StopShortcut.firstDefault(saved: nil, offered: true, talk: talk, open: open) == nil)
        // A stop shortcut the user picked is never replaced.
        let own = Shortcut("control+option+cmd+.")!
        #expect(StopShortcut.firstDefault(saved: own, offered: false, talk: talk, open: open) == nil)
    }

    @Test func theDefaultNeverTakesTheUsersOwnTalkOrOpenShortcut() {
        #expect(StopShortcut.firstDefault(saved: nil, offered: false, talk: .defaultStop, open: open) == nil)
        #expect(StopShortcut.firstDefault(saved: nil, offered: false, talk: talk, open: .defaultStop) == nil)
        #expect(StopShortcut.firstDefault(saved: nil, offered: false, talk: talk, open: nil) == .defaultStop)
    }

    @Test func stopIsOfferedOnlyWhileSomethingRuns() {
        func can(active: Bool = false, queued: Bool = false, pending: Bool = false, firstLook: Bool = false,
                 busy: Bool = false) -> Bool {
            StopShortcut.canStop(activeTask: active, queuedTask: queued, pendingRequest: pending, firstLook: firstLook,
                                 agentBusy: busy)
        }
        #expect(!can())
        #expect(can(active: true))
        #expect(can(queued: true))
        #expect(can(pending: true))
        #expect(can(firstLook: true))
        #expect(can(busy: true))
    }

    @Test func aMenuItemShowsOnlyAOneCharacterKey() {
        #expect(Shortcut("option+cmd+k")!.menuKey == "k")
        #expect(Shortcut.defaultTalk.menuKey == nil, "Space")
        #expect(Shortcut(keyCode: 105, modifiers: []).menuKey == nil, "F13")
        #expect(Shortcut(keyCode: 123, modifiers: [.cmd]).menuKey == nil, "an arrow")
        #expect(Shortcut(keyCode: 200, modifiers: [.cmd]).menuKey == nil, "an unknown key")
    }

    @Test func theStopShortcutSurvivesSaveAndLoadAndRemovalStaysRemoved() {
        let name = "compass.tests.stop.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        var s = CompanionSettings()
        s.stop = .defaultStop
        s.save(to: d)
        #expect(CompanionSettings.load(from: d).stop == .defaultStop)
        s.stop = nil
        s.save(to: d)
        #expect(CompanionSettings.load(from: d).stop == nil)
    }
}
