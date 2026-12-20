import AppKit
import CompassClient
import CompassCore
import SwiftUI

/// `CompassApp --shot NAME`: render one window with sample data so the
/// design can be checked against the mock. No brain, no microphone, no prompts.
enum Shots {
    static var keep: [AnyObject] = []
    static let suite = "ai.compass.app.shots"

    /// Sample settings go to a throwaway suite. They used to go to the user's
    /// own settings: a shot of the dry-run page left the real install on the
    /// Demo model, which plans and never acts.
    static func isolateSettings(store given: UserDefaults? = nil) {
        guard let store = given ?? UserDefaults(suiteName: suite) else { exit(2) }
        if given == nil { store.removePersistentDomain(forName: suite) }
        AppState.store = store
        HistoryStore.enabled = false
    }

    /// `--shot permission-guide-live`: the real helper panel next to a
    /// stand-in window of this app, for about 2.5 seconds. Never System
    /// Settings, and no permission is read, asked for or changed: "granted"
    /// is a flag here. Prints where the panel stood before and after the
    /// stand-in moved and whether it left once granted; exit 0 when it
    /// followed the window and left.
    static func guideLive() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let visible = NSScreen.main?.visibleFrame else { exit(2) }
        let stand = NSWindow(contentRect: NSRect(x: visible.midX - 420, y: visible.midY - 160, width: 560, height: 380),
                             styleMask: [.titled], backing: .buffered, defer: false)
        stand.title = "Stand-in for System Settings"
        stand.alphaValue = 0.05  // listed by the window server, barely seen
        stand.ignoresMouseEvents = true
        stand.isReleasedWhenClosed = false
        stand.orderFrontRegardless()
        keep.append(stand)
        let guide = PermissionGuideController()
        var granted = false
        guide.settingsPIDs = { [ProcessInfo.processInfo.processIdentifier] }
        guide.granted = { _ in granted }
        guide.show(pane: PermissionGuide.Page.accessibility.rawValue)
        var report: [String: Any] = [:]
        func beside(_ panel: NSRect?) -> Bool {
            guard let panel else { return false }
            return abs(panel.minX - (stand.frame.maxX + PermissionGuide.gap)) < 1
                && abs(panel.maxY - (stand.frame.maxY - PermissionGuide.topInset)) < 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            report["first"] = guide.shownFrame.map { NSStringFromRect($0) } ?? "not shown"
            report["beside_at_first"] = beside(guide.shownFrame)
            stand.setFrameOrigin(NSPoint(x: stand.frame.minX + 90, y: stand.frame.minY - 50))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            report["after_move"] = guide.shownFrame.map { NSStringFromRect($0) } ?? "not shown"
            report["beside_after_move"] = beside(guide.shownFrame)
            granted = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            report["gone_once_granted"] = guide.shownFrame == nil
            report["stand_in"] = NSStringFromRect(stand.frame)
            let ok = report["beside_at_first"] as? Bool == true && report["beside_after_move"] as? Bool == true
                && report["gone_once_granted"] as? Bool == true
            report["ok"] = ok
            if let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                FileHandle.standardOutput.write(d + Data("\n".utf8))
            }
            exit(ok ? 0 : 1)
        }
        app.run()
        exit(1)
    }

    static func run(name: String, argv: [String]) {
        isolateSettings()
        if name == "permission-guide-live" { guideLive() }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let i = argv.firstIndex(of: "--theme"), i + 1 < argv.count {
            app.appearance = NSAppearance(named: argv[i + 1] == "dark" ? .darkAqua : .aqua)
        }
        let state = sample()
        let w: NSWindow
        switch name {
        case "notes", "notes-empty":  // the Notes window for the running task, with notes and before the first one
            state.brainSession = "shot"
            state.tasks[0].run = TaskBook.run(session: "shot", task: state.tasks[0].id)
            state.tasks[0].notes = name == "notes" ? sampleNotes : []
            w = AppWindows.make(name, state: state)
        case "instructions", "instructions-own-brain":  // Settings > Privacy > Standing instructions, by itself
            state.provider = "OpenAI"
            if name == "instructions-own-brain" { state.autoStartBrain = false }  // the user runs their own brain
            // A titled window: `screencapture -l` cannot read a borderless one that is off screen.
            w = NSWindow(contentViewController: NSHostingController(rootView: Form {
                InstructionsSection(state: state, draft: sampleInstructions)
            }.formStyle(.grouped).tint(P.canopy).frame(width: 530, height: name == "instructions" ? 330 : 390)))
            w.styleMask = [.titled]
            w.title = "Settings"
        case "permission-guide", "permission-guide-screen", "permission-guide-left":
            // The helper shown next to System Settings (on its right, or its left when there is no room).
            let page: PermissionGuide.Page = name == "permission-guide-screen" ? .screenRecording : .accessibility
            w = bare(PermissionGuideView(words: PermissionGuide.words(page), side: name == "permission-guide-left" ? .left : .right)
                .padding(20).background(P.surfaceSunken))
        case "pill-listening":  // the overlay's pill with the live microphone meter
            w = bare(LabelPill(state: .listening, text: "Listening", levels: sampleLevels, onStop: {})
                .padding(24).background(P.surfaceSunken))
        case "popover", "popover-demo", "popover-idle", "popover-permission", "popover-listening":
            state.provider = "OpenAI"
            if name == "popover-idle" || name == "popover-permission" || name == "popover-listening" {
                state.tasks = []
                state.label = .idle
            }
            if name == "popover-listening" {  // push to talk held: the word and the live meter
                state.listening = true
                state.label = .listening
                state.overlay.model.meter.show(sampleLevels)
            }
            if name == "popover-permission" {
                state.status = .off
                state.mode = .dryRun
                state.showProblem(ScreenCapturer.needsAccessibility)
            }
            if name == "popover-demo" {  // the Demo model with a Codex CLI signed in
                state.provider = "Demo"
                state.model = "demo"
                state.status = .off
                state.tasks = []
                state.chatgptSignIn = .chatgpt
                state.keyIsSaved = { _ in false }
            }
            let host = NSHostingView(rootView: PopoverView(state: state)
                .background(P.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover).stroke(P.hairline, lineWidth: 0.5)))
            let size = host.fittingSize
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = host
        case _ where name == "onboarding" || name.hasPrefix("onboarding-"):
            // Preview account setup or permissions.
            let step = OnboardingRender.step(named: String(name.dropFirst("onboarding".count).drop { $0 == "-" }))
            w = AppWindows.make("onboarding", state: state)
            w.contentViewController = NSHostingController(rootView: OnboardingView(state: state, flow: .init(step: step)))
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        default:
            w = AppWindows.make(name, state: state)
        }
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // `--png PATH`: any shot drawn from its own views into a file, off
        // screen, with no screen capture (so it needs no Screen Recording).
        if let i = argv.firstIndex(of: "--png"), i + 1 < argv.count {
            let url = URL(fileURLWithPath: argv[i + 1])
            w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + (name.hasPrefix("popover") ? 0.3 : 0.8)) {
                SelfTest.png(w, to: url)
                exit(FileManager.default.fileExists(atPath: url.path) ? 0 : 1)
            }
            app.run()
            return
        }
        // `--offscreen`: outside every display, so the window is never in the
        // user's way; `screencapture -l` still reads it by its window id.
        if argv.contains("--offscreen") { w.setFrameOrigin(NSPoint(x: -20000, y: -20000)) } else { w.center() }
        w.orderFrontRegardless()
        keep.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let mainH = CGDisplayBounds(CGMainDisplayID()).height
            let f = w.frame
            let s = String(format: "%.0f,%.0f,%.0f,%.0f", f.minX, mainH - f.maxY, f.width, f.height)
            // Window id for `screencapture -l` (captures only this window).
            if let i = argv.firstIndex(of: "--frame-file"), i + 1 < argv.count {
                try? String(w.windowNumber).write(toFile: argv[i + 1], atomically: true, encoding: .utf8)
            }
            print("window \(w.windowNumber) \(s)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        app.run()
    }

    /// A speaking voice as the live meter draws it (oldest bar first).
    static let sampleLevels: [Double] = [0.12, 0.34, 0.58, 0.41, 0.72, 0.9, 0.55, 0.3, 0.46]

    static let sampleInstructions = "Answer in French.\nNever close my editor.\nUse 24-hour times."

    /// Notes as the agent writes them while it works (made up for the shot).
    static let sampleNotes = [
        "Directory is open in the front window; the search field is at the top.",
        "Typed \"Jev\" into the search field.",
        "Pressing Search needs a confirmation: waiting for it.",
    ]

    /// A borderless window sized to one view (a pill, a small panel).
    static func bare<V: View>(_ view: V) -> NSWindow {
        let host = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.contentView = host
        return w
    }

    /// Sample tasks shaped like the design mock. Never saved to disk.
    static func sample() -> AppState {
        let s = AppState.shared
        s.keyIsSaved = { _ in true }  // the sample has a working model: no Keychain read, no offer
        s.chatgptSignIn = .missing  // and the Codex CLI is never run for a shot
        s.status = .connected
        s.label = .waiting
        s.mode = .background
        let now = Date()
        func step(_ id: String, _ line: String, _ text: String, _ st: Step.Status, _ c: [Double], waited: Double? = nil) -> Step {
            var x = Step(id: id, line: line, text: text, status: st)
            if c.count == 6 { (x.see, x.send, x.think, x.act, x.app, x.check) = (c[0], c[1], c[2], c[3], c[4], c[5]) }
            x.waitedMs = waited
            return x
        }
        var current = TaskRecord(id: "9", title: "Search for Jev", state: "active", started: now.addingTimeInterval(-6), mode: "background")
        current.steps = [
            step("c1", "say \"search for Jev\"", "Heard \"search for Jev\"", .done, [120, 60, 520, 40, 80, 80]),
            step("c2", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 60, 210, 130]),
            step("c3", "type \"Jev\"", "Typed \"Jev\"", .done, [80, 40, 430, 90, 120, 80]),
            step("c4", "click 852 116", "Press Search", .waiting, []),
            step("c5", "done \"Check the results\"", "Check the results", .todo, []),
        ]
        var t1 = TaskRecord(id: "8", title: "Search for Jev", state: "done", started: now.addingTimeInterval(-600), ended: now.addingTimeInterval(-591.6), mode: "background",
                            notes: ["Typed Jev in Directory and pressed Search after the 3 s confirm. One result, Jev Lindqvist."])
        t1.steps = [
            step("a1", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 120, 180, 100]),
            step("a2", "type \"Jev\"", "Typed into the field", .done, [80, 40, 430, 90, 120, 80]),
            step("a3", "click 852 116", "Pressed Search", .done, [90, 40, 410, 3260, 120, 100], waited: 3000),
            step("a4", "check \"Results for Jev\"", "Confirmed one result", .done, [60, 30, 300, 0, 0, 70]),
        ]
        let t2 = TaskRecord(id: "7", title: "Rename the Q4 deck in Finder", state: "done", started: now.addingTimeInterval(-7200), ended: now.addingTimeInterval(-7186), mode: "background")
        let t3 = TaskRecord(id: "6", title: "Find the Kitehouse invoice in Mail", state: "done", started: now.addingTimeInterval(-14400), ended: now.addingTimeInterval(-14378), mode: "dry-run")
        let t4 = TaskRecord(id: "5", title: "Book Thursday 3 pm with Sam", state: "stopped", started: now.addingTimeInterval(-90000), ended: now.addingTimeInterval(-89991), mode: "background")
        s.tasks = [current, t1, t2, t3, t4]
        return s
    }
}

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
