import CompassCore
import Foundation

/// What a session tells the task recorder. Called on the main queue.
public protocol TaskRecording: AnyObject {
    /// A `task.updated` from the brain; `key` is "<session>/<task id>".
    func task(_ key: String, state: String)
    /// A frame that was just sent to the brain. Only those: a frame the
    /// capture held back (a focused password field, Accessibility off) or
    /// masked away in Private mode never comes here, so a recording shows
    /// exactly what the model was shown and nothing more.
    func frame(_ frame: CapturedFrame)
    /// Stop, or Esc twice.
    func stopped()
    /// The session closed: disconnect, reconnect or quit.
    func sessionEnded()
}

/// Settings > Privacy > Record tasks: saves each task as a video in the
/// Recordings folder on this Mac. Nothing is uploaded and the brain never
/// hears of it. It opens no capture of its own: its only pictures are the
/// frames the session hands it after sending them.
///
/// Decoding, encoding and every file operation run on one serial queue, so
/// the main thread only hands a frame over. When that queue falls behind,
/// new frames are dropped from the recording rather than piling up.
public final class TaskRecorder: TaskRecording {
    public let directory: URL
    /// Diagnostics (a file saved or lost), never the task's words.
    public var onLog: ((String) -> Void)?

    let queue = DispatchQueue(label: "compass.recording", qos: .utility)
    private let lock = NSLock()
    private var plan = TaskRecordingPlan()
    private var take: Take?
    private var pending = 0
    private var dropped = 0
    private var cancelCap: (() -> Void)?

    /// Frames waiting for the queue before new ones are dropped.
    var maxPending = 8
    var maxAge = RecordingFiles.maxAge
    var maxBytes = RecordingFiles.maxBytes
    // Replaceable in tests: the clock for the length cap, the wall clock and
    // time zone for file names, the writer, and the cap's timer.
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var date: () -> Date = { Date() }
    var timeZone: () -> TimeZone = { .current }
    var makeSink: (URL) -> RecordingSink = { MP4Recording(url: $0) }
    /// Runs `work` after a delay and returns its cancel. It must not call back
    /// before it returns.
    var scheduleCap: (TimeInterval, @escaping () -> Void) -> () -> Void = { delay, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    /// One recording. Its sink and file names are touched on `queue` only.
    final class Take {
        let started: Date
        var sink: RecordingSink?
        var partial: URL?
        var name: String?
        init(started: Date) { self.started = started }
    }

    public init(directory: URL) {
        self.directory = directory
    }

    public var isRecording: Bool { lock.withLock { plan.recording } }
    public var enabled: Bool { lock.withLock { plan.enabled } }
    /// Frames left out of recordings because the queue was behind.
    public var framesDropped: Int { lock.withLock { dropped } }

    /// How long one recording may run (default 10 minutes).
    var maxDuration: TimeInterval {
        get { lock.withLock { plan.maxDuration } }
        set { lock.withLock { plan.maxDuration = newValue } }
    }

    // MARK: What the session and the app tell it

    public func setEnabled(_ on: Bool) {
        change { $0.setEnabled(on) }
    }

    public func task(_ key: String, state: String) {
        let t = now()
        change { $0.task(key, state: state, now: t) }
    }

    public func stopped() {
        change { $0.stop() }
    }

    public func sessionEnded() {
        change { $0.sessionEnded() }
    }

    /// The length cap. The timer calls it, and so does every frame, so a late
    /// timer never lets a recording run on.
    func tick() {
        let t = now()
        change { $0.tick(now: t) }
    }

    public func frame(_ frame: CapturedFrame) {
        tick()
        lock.lock()
        guard let take else {  // no task is being recorded: the frame is not kept anywhere
            lock.unlock()
            return
        }
        guard pending < maxPending else {
            dropped += 1
            lock.unlock()
            return
        }
        pending += 1
        lock.unlock()
        let jpeg = frame.jpeg
        // When the pixels were on screen, as the brain is told (FrameMeta.captured).
        let time = frame.captured.map { min($0, frame.ts) } ?? frame.ts
        queue.async { [self] in
            take.sink?.append(jpeg: jpeg, at: time)
            lock.withLock { pending -= 1 }
        }
    }

    // MARK: Start and end

    private func change(_ step: (inout TaskRecordingPlan) -> [TaskRecordingPlan.Action]) {
        lock.lock()
        defer { lock.unlock() }
        for action in step(&plan) {
            switch action {
            case .finish:
                cancelCap?()
                cancelCap = nil
                guard let ending = take else { continue }
                take = nil
                queue.async { [self] in close(ending) }
            case .start:
                let starting = Take(started: date())
                take = starting
                cancelCap = scheduleCap(plan.maxDuration) { [weak self] in self?.tick() }
                queue.async { [self] in open(starting) }
            }
        }
    }

    /// On the queue: make room, then name the file. The writer itself starts
    /// with the first frame, so a task that sent no frame leaves no file.
    private func open(_ take: Take) {
        guard prepareFolder() else {
            onLog?("recording: the Recordings folder could not be made; this task is not recorded")
            return
        }
        // The queue is serial, so the recording before this one is finalized
        // by now: anything still marked in progress is left from a run that died.
        removePartialsNow()
        pruneNow(now: take.started)
        let fm = FileManager.default
        let name = RecordingFiles.freeName(for: take.started, timeZone: timeZone()) {
            fm.fileExists(atPath: self.directory.appendingPathComponent($0).path)
        }
        take.name = name
        let partial = directory.appendingPathComponent(RecordingFiles.partialName(name))
        take.partial = partial
        take.sink = makeSink(partial)
    }

    /// On the queue: finalize and give the file its name, or remove what is left.
    private func close(_ take: Take) {
        guard let sink = take.sink, let partial = take.partial, let name = take.name else { return }
        take.sink = nil
        let fm = FileManager.default
        let saved = directory.appendingPathComponent(name)
        if sink.finish(), (try? fm.moveItem(at: partial, to: saved)) != nil {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: saved.path)
            onLog?("recording saved: \(name)")
        } else {
            let had = fm.fileExists(atPath: partial.path)
            try? fm.removeItem(at: partial)
            if had { onLog?("recording: \(name) could not be finalized and was removed") }
        }
    }

    // MARK: The folder

    /// Makes the Recordings folder, readable by the user alone. One that is
    /// already there is closed to everyone else first; one that belongs to
    /// another user is refused (nothing is recorded). Safe on any thread.
    @discardableResult
    public func prepareFolder() -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory) else {
            return (try? fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])) != nil
        }
        let path = directory.resolvingSymlinksInPath().path
        guard isDirectory.boolValue, let attributes = try? fm.attributesOfItem(atPath: path),
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { return false }
        if let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue, mode & 0o077 != 0 {
            guard (try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)) != nil else { return false }
        }
        return true
    }

    private func removePartialsNow() {
        RecordingFiles.partials(directory).forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// Recordings past 14 days go, then the oldest until the rest fit in 2 GB.
    private func pruneNow(now: Date) {
        let gone = RecordingFiles.expired(RecordingFiles.list(directory), now: now, maxAge: maxAge, maxBytes: maxBytes)
        gone.forEach { try? FileManager.default.removeItem(at: $0) }
        if !gone.isEmpty { onLog?("recording: removed \(gone.count) old recording\(gone.count == 1 ? "" : "s")") }
    }

    /// At launch: a recording the last run could not finalize (it crashed or
    /// was killed) does not play, so it goes. Recordings past their time go
    /// too, so they do not outstay 14 days while recording is off and no new
    /// one starts. Never while a recording is being written.
    public func tidy() {
        let now = date()
        queue.async { [self] in
            guard lock.withLock({ take == nil }) else { return }
            removePartialsNow()
            pruneNow(now: now)
        }
    }

    /// The finished recordings, read on the queue; `done` runs on the main queue.
    public func list(_ done: @escaping ([RecordingFiles.File]) -> Void) {
        queue.async { [self] in
            let files = RecordingFiles.list(directory)
            DispatchQueue.main.async { done(files) }
        }
    }

    /// Settings > Privacy > Delete All: ends the recording in progress and
    /// removes every recording, that one included. `done` runs on the main queue.
    public func deleteAll(_ done: (() -> Void)? = nil) {
        stopped()
        queue.async { [self] in
            let fm = FileManager.default
            (RecordingFiles.list(directory).map(\.url) + RecordingFiles.partials(directory)).forEach { try? fm.removeItem(at: $0) }
            if let done { DispatchQueue.main.async(execute: done) }
        }
    }

    /// Waits until everything asked so far is on disk. False when it took
    /// longer than `timeout`.
    @discardableResult
    public func flush(timeout: TimeInterval = 15) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// The app quits: end the recording and wait a moment for the file to be
    /// finalized. One that does not make it is removed at the next launch.
    public func shutdown(timeout: TimeInterval = 3) {
        sessionEnded()
        flush(timeout: timeout)
    }
}
