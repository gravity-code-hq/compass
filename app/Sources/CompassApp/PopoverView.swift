import CompassClient
import CompassCore
import SwiftUI

/// The same command box opens from the menu bar and the global shortcut.
struct PopoverView: View {
    static let preferredWidth: CGFloat = 720
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var openNotes: () -> Void = {}
    /// The tallest the box may be on the screen it opens on
    /// (`CommandBox.maxHeight`); nil for previews and `--shot` renders.
    var maximumHeight: CGFloat?
    var width = Self.preferredWidth
    @ViewState private var activityHeight: CGFloat = 0
    @FocusState var askFocused: Bool

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                header
                askField
            }
            .padding(22)

            if maximumHeight != nil {
                // Keep the composer in reach even for long answers or task histories.
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                activity
            }
        }
        .frame(width: width)
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface)
        .onAppear { askFocused = true }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 14) {
            if state.status == .connected { sending }
            if let note = state.brainNote, state.status != .connected { brainProblem(note) }
            if let offer = state.modelOffer { modelOffer(offer) }
            if let cut = state.resumeOffer { resumeNotice(cut) }
            if let t = state.current { now(t) }
            if let a = state.answer {
                if state.answerIsProblem, let fix = Self.permissionFix(a) {
                    permissionNotice(fix)
                } else {
                    answerCard(a)
                }
            }
            if let note = state.talkMovedNote ?? state.shortcutNote {
                shortcutNotice(note, dismissable: state.talkMovedNote != nil)
            }
            if let note = state.updateNote { updateNotice(note) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.bottom, 18)
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return ("Not connected", P.ink3)
        case .connecting: return ("Connecting", P.hold)
        case .unreachable: return ("Not reachable", P.cutaway)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            return s == .idle ? ("Ready", P.landed) : (s.word, s.dot)
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton()) }
        }
        .accessibilityElement(children: .combine)
    }

    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        HStack {
            Text(BrainLaunch.provider(named: state.provider).scripted
                 ? "Connect an AI provider to run tasks." : "\(state.provider) needs an API key.")
                .font(.body).foregroundStyle(P.ink)
            Spacer()
            Button(offer.provider == nil ? "Connect AI" : offer.title) {
                if !state.acceptModelOffer() { state.runOnboarding() }
            }
            .buttonStyle(SecondaryButton())
        }
        .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    /// What streams, and to whom, while connected.
    var sending: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock").foregroundStyle(P.ink2).accessibilityHidden(true)
            Text(state.sendingText).font(.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    var header: some View {
        HStack(spacing: 10) {
            BrandMark(size: 24)
            Text("Compass").font(.system(size: 19, weight: .bold)).foregroundStyle(P.ink)
            Spacer()
            if state.live {
                Button("Stop Live") { state.setLive(false) }
                    .buttonStyle(SecondaryButton())
                    .help(state.liveDetail ?? "Stop sharing live audio and screen")
            }
            HStack(spacing: 6) {
                Circle().fill(statusText.1).frame(width: 7, height: 7)
                Text(statusText.0).font(.system(.body, weight: .medium)).foregroundStyle(P.ink2)
            }
            .accessibilityElement(children: .combine)
            Button(action: openNotes) {
                Image(systemName: "note.text").frame(width: 28, height: 28)
            }
            .accessibilityLabel("Notes").help("Notes for the running task")
            Button(action: openHistory) {
                Image(systemName: "clock.arrow.circlepath").frame(width: 28, height: 28)
            }
            .accessibilityLabel("History").help("History")
            Button(action: openSettings) {
                Image(systemName: "gearshape").frame(width: 28, height: 28)
            }
            .accessibilityLabel("Settings").help("Settings")
        }
        .font(.system(size: 17)).foregroundStyle(P.ink2).buttonStyle(.plain)
    }

    /// Keep the user's chosen behavior visible without asking them to pick a mode on every request.
    var actionHint: String? {
        if BrainLaunch.provider(named: state.provider).scripted { return nil }
        switch state.effectiveMode {
        case .background: return nil
        case .dryRun: return "Preview only"
        case .guide: return "You click"
        case .drive: return "Controls your pointer"
        }
    }

    var askField: some View {
        let empty = state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 16) {
            TextField("What would you like Compass to do?", text: $state.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .foregroundStyle(P.ink)
                .lineLimit(2...5)
                .focused($askFocused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard press.modifiers.isEmpty else { return .ignored }
                    state.ask(state.draft)
                    return .handled
                }
                .onSubmit { state.ask(state.draft) }
            HStack(spacing: 10) {
                if !state.live {
                    Button { state.listening ? state.stopListening() : state.startListening() } label: {
                        Image(systemName: state.listening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(state.listening ? .white : P.ink)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(state.listening ? OB.action : P.surface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(state.listening ? "Stop listening" : "Talk")
                    .help("Hold \(state.companion.talk.display) to talk")
                    if state.listening {
                        Text("Listening…").foregroundStyle(P.ink)
                        // What the microphone hears, next to the word (which stays the signal).
                        MicLevelView(meter: state.overlay.model.meter)
                    } else if let hint = actionHint {
                        Button(action: openSettings) {
                            HStack(spacing: 4) {
                                Text(hint)
                                Image(systemName: "gearshape").font(.caption)
                            }
                        }
                        .buttonStyle(LinkButton())
                        .help(state.effectiveMode.note + " Change in Settings.")
                    } else {
                        Text("Hold \(state.companion.talk.display) to talk")
                            .font(.body).foregroundStyle(P.ink2)
                            .accessibilityLabel("Hold \(state.companion.talk.words) to talk")
                    }
                } else {
                    Text("Live microphone on").font(.body).foregroundStyle(P.ink)
                    MicLevelView(meter: state.overlay.model.meter)
                }
                Spacer()
                Button { state.ask(state.draft) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold))
                        .foregroundStyle(empty ? P.ink2 : .white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(empty ? P.surface : OB.action))
                }
                .buttonStyle(.plain).disabled(empty)
                .accessibilityLabel("Send request").help("Send request")
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(askFocused ? P.canopy.opacity(0.55) : P.hairlineStrong))
    }

    /// Under the talk hint: the shortcut was changed for this Mac, or the
    /// chosen one is held by macOS or another app (also in Settings > Shortcuts).
    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 10)).foregroundStyle(P.hold)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton())
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton())
            }
        }
    }

    /// The opt-in daily check found a newer release: it only tells, the user downloads.
    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 10)).foregroundStyle(P.sky)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton())
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    /// A task was cut off when the app or the brain quit: ask for it again
    /// (with the notes it had), or drop it. It never resumes by itself.
    func resumeNotice(_ cut: ResumeRecord) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.clockwise.circle").font(.system(size: 10)).foregroundStyle(P.hold)
            Text(cut.offerLine).font(T.caption).foregroundStyle(P.ink2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Resume") { state.resumeTask() }.buttonStyle(LinkButton())
                .help("Asks for it again with the notes it had; part of it may already be done. " + state.effectiveMode.note)
            Button("Dismiss") { state.dismissResume() }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    struct PermissionFix {
        let title, detail, pane: String
    }

    static func permissionFix(_ text: String) -> PermissionFix? {
        if text == ScreenCapturer.needsAccessibility || text == InputReadiness.accessibility().full {
            return PermissionFix(title: "Allow \(ControlPermission.name())",
                                 detail: "Screen sharing is paused until Compass can hide password fields.",
                                 pane: "Privacy_Accessibility")
        }
        if text == InputReadiness.screenRecording().full {
            return PermissionFix(title: "Allow Screen Recording", detail: "Turn on Compass, then reopen the app.",
                                 pane: "Privacy_ScreenCapture")
        }
        if text == InputReadiness.microphone(.denied)?.full {
            return PermissionFix(title: "Allow Microphone", detail: "Enable it to talk, or type your request.",
                                 pane: "Privacy_Microphone")
        }
        return nil
    }

    func permissionNotice(_ fix: PermissionFix) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "lock").font(.system(size: 18)).foregroundStyle(P.ink2)
            VStack(alignment: .leading, spacing: 4) {
                Text(fix.title).font(.system(.title3, weight: .semibold)).foregroundStyle(P.ink)
                Text(fix.detail).font(.body).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Open Settings") { PermissionsModel.open(fix.pane) }
                .buttonStyle(OBSecondaryButton())
                .accessibilityHint(fix.title)
            Button { state.answer = nil } label: {
                Image(systemName: "xmark").foregroundStyle(P.ink2).frame(width: 20, height: 24)
            }
            .buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(.bottom, 4)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let grants = state.currentPermissions()
            switch fix.pane {
            case "Privacy_Accessibility" where grants.accessibility,
                 "Privacy_ScreenCapture" where grants.screenRecordingWorks,
                 "Privacy_Microphone" where grants.microphone == .allowed:
                state.answer = nil
            default: break
            }
        }
    }

    /// The latest answer in words: copy it, or type it into the field you were in.
    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(text: state.answerIsProblem ? "What happened" : "Answer",
                          trailing: AnyView(Button("Dismiss") { state.answer = nil }.buttonStyle(LinkButton())))
            Text(text).font(.system(size: 15)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                if !state.answerIsProblem {  // an error is for reading, never for typing into an app
                    Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                        .help("Types the answer into the field you were in, through the safety checks, in the current mode.")
                } else {
                    Button("Copy a report") { state.copyReport() }.buttonStyle(SecondaryButton())
                        .help(DiagnosticReport.contents)
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now")
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(t.title).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Text(elapsed(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink2)
                        Button { state.stop() } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.cutaway).frame(width: 7, height: 7)
                                Text("Stop").font(T.label).foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(Capsule().fill(P.surface))
                            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop task")
                        .help(state.stopHint)
                    }
                    .padding(.bottom, 8)
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(P.hairlineStrong).frame(width: 1).padding(.leading, 7.5).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(t.steps) { s in
                                stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time).background(Circle().fill(P.surfaceSunken))
            Text(s.text).font(s.status == .active || s.status == .waiting ? T.headline : T.body)
                .foregroundStyle(s.status == .todo ? P.ink3 : P.ink).lineLimit(1)
            Spacer()
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.mono).foregroundStyle(P.hold)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}
