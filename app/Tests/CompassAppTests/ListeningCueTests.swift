import AVFoundation
import Foundation
import CompassClient
import CompassCore
import Testing
@testable import CompassApp

/// What happened, in order: the cues that played and the microphone calls.
private final class CueLog {
    var events: [String] = []
}

private final class LoggedMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    let log: CueLog
    init(_ log: CueLog) { self.log = log }
    func start() throws { log.events.append("mic open") }
    func stop() { log.events.append("mic close") }
}

private final class LoggedCues: ListeningCuePlaying {
    let log: CueLog
    init(_ log: CueLog) { self.log = log }
    func play(_ cue: ListeningCue) { log.events.append("cue \(cue.rawValue)") }
}

/// An AppState that can listen, with a fake microphone and a fake player.
/// The work scheduled after the start sound is kept, so the test runs it.
@MainActor
private func cueState(_ log: CueLog, suite: String = "ai.compass.app.listening-cue-tests",
                      fresh: Bool = true) -> (AppState, () -> Void) {
    KeychainStore.service = "ai.compass.listening-cue-tests"
    let store = UserDefaults(suiteName: suite)!
    if fresh { store.removePersistentDomain(forName: suite) }
    let s = AppState(store: store, mic: LoggedMic(log))
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
    s.startAudioWatch = { _ in { } }
    s.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
    s.recordReadiness = { _ in }
    s.session = ClientSession(config: SessionConfig())
    s.status = .connected
    s.listeningCues = LoggedCues(log)
    var pending: [DispatchWorkItem] = []
    s.scheduleAfterCue = { delay, work in
        #expect(delay == ListeningCue.microphoneLead)
        pending.append(work)
    }
    return (s, {
        let due = pending
        pending.removeAll()
        due.forEach { $0.perform() }
    })
}

// MARK: - The decision

@Test func aCuePlaysOnlyWithTheSettingOnAndNeverInAQuietSession() {
    #expect(ListeningCue.cue(.start, soundsOn: true, quiet: false) == .start)
    #expect(ListeningCue.cue(.stop, soundsOn: true, quiet: false) == .stop)
    #expect(ListeningCue.cue(.start, soundsOn: false, quiet: false) == nil)
    #expect(ListeningCue.cue(.stop, soundsOn: false, quiet: false) == nil)
    #expect(ListeningCue.cue(.start, soundsOn: true, quiet: true) == nil)
    #expect(ListeningCue.cue(.stop, soundsOn: true, quiet: true) == nil)
}

@Test func theMicrophoneOpensOnlyAfterTheStartSoundHasEnded() {
    #expect(ListeningCue.microphoneLead > ListeningCue.duration)
    #expect(ListeningCue.microphoneLead <= 0.2, "a short wait: the first word must not be cut off")
}

@Test func eachCueIsAShortQuietWAV() {
    for cue in ListeningCue.allCases {
        let wav = cue.wav(sampleRate: 44_100)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
        let samples = Int(44_100 * ListeningCue.duration)
        #expect(wav.count == 44 + samples * 2)
        var peak = 0
        var i = 44
        while i + 1 < wav.count {
            let v = Int(Int16(bitPattern: UInt16(wav[i]) | UInt16(wav[i + 1]) << 8))
            peak = max(peak, abs(v))
            i += 2
        }
        #expect(peak > 2000 && peak <= 8192, "audible, and a quarter of full scale at most")
        #expect(wav[44] == 0 && wav[45] == 0, "starts at silence: no click")
    }
    #expect(ListeningCue.start.wav() != ListeningCue.stop.wav())
}

@Test func theSystemPlayerAcceptsTheSynthesizedCues() throws {
    // Decoded only: nothing is played here.
    for cue in ListeningCue.allCases {
        let player = try AVAudioPlayer(data: cue.wav(), fileTypeHint: AVFileType.wav.rawValue)
        #expect(abs(player.duration - ListeningCue.duration) < 0.005)
        #expect(player.numberOfChannels == 1)
        #expect(!player.isPlaying)
    }
}

// MARK: - Push to talk

@MainActor @Test func theStartSoundPlaysBeforeTheMicrophoneOpensAndTheStopSoundAfterItCloses() {
    let log = CueLog()
    let (state, runScheduled) = cueState(log)
    #expect(state.listeningSounds, "on by default")

    state.startListening()
    #expect(log.events == ["cue start"])
    #expect(!state.listening, "the microphone is still closed while the sound plays")

    state.startListening()  // the shortcut again while the sound plays: nothing more
    #expect(log.events == ["cue start"])

    runScheduled()
    #expect(log.events == ["cue start", "mic open"])
    #expect(state.listening)
    #expect(state.overlay.model.state == .listening)

    state.stopListening()
    #expect(log.events == ["cue start", "mic open", "mic close", "cue stop"])
    #expect(!state.listening)
}

@MainActor @Test func withTheSettingOffNothingPlaysAndTheMicrophoneOpensAtOnce() {
    let log = CueLog()
    let (state, runScheduled) = cueState(log)
    state.listeningSounds = false

    state.startListening()
    #expect(log.events == ["mic open"])
    #expect(state.listening)
    runScheduled()
    state.stopListening()
    #expect(log.events == ["mic open", "mic close"])
}

@MainActor @Test func aQuietSessionPlaysNothing() {
    let log = CueLog()
    let (state, _) = cueState(log)
    state.quietSessions = true
    state.startListening()
    state.stopListening()
    #expect(log.events == ["mic open", "mic close"])
}

@MainActor @Test func withoutAPlayerNothingPlaysAndTheMicrophoneOpensAtOnce() {
    // Tests, --shot and --self-test never install a player.
    let log = CueLog()
    let (state, _) = cueState(log)
    state.listeningCues = nil
    state.startListening()
    #expect(log.events == ["mic open"])
    state.stopListening()
    #expect(log.events == ["mic open", "mic close"])
}

@MainActor @Test func releasingTheKeysWhileTheStartSoundPlaysNeverOpensTheMicrophone() {
    let log = CueLog()
    let (state, runScheduled) = cueState(log)
    state.startListening()
    state.stopListening()
    runScheduled()
    #expect(log.events == ["cue start"], "nothing was recorded, so no stop sound either")
    #expect(!state.listening)

    // The next press works as usual.
    state.startListening()
    runScheduled()
    #expect(state.listening)
    state.stopListening()
    #expect(log.events == ["cue start", "cue start", "mic open", "mic close", "cue stop"])
}

@MainActor @Test func liveTurnedOnWhileTheStartSoundPlaysKeepsPushToTalkClosed() {
    let log = CueLog()
    let (state, runScheduled) = cueState(log)
    state.startListening()
    state.live = true  // as setLive(true) leaves it
    runScheduled()
    #expect(log.events == ["cue start"])
    #expect(!state.listening)
}

@MainActor @Test func theListeningSoundsSettingIsSaved() {
    let suite = "ai.compass.app.listening-cue-saved-tests"
    let (first, _) = cueState(CueLog(), suite: suite)
    #expect(first.listeningSounds)
    first.listeningSounds = false
    let (second, _) = cueState(CueLog(), suite: suite, fresh: false)
    #expect(!second.listeningSounds)
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
}
