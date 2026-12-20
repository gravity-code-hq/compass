import Foundation

/// The user's task as the app last saw it running: enough to ask for it
/// again after the app or the brain quit or crashed in the middle of it.
public struct ResumeRecord: Codable, Equatable, Sendable {
    /// `resumed` on `input.text.append` (MAX_RESUMED_NOTES and
    /// MAX_RESUMED_NOTE_CHARS in server/session.py), in Unicode scalars.
    public static let maxNotes = 10
    public static let maxNoteChars = 300

    /// The request as the user gave it (`task.updated` title).
    public var title: String
    /// The task's latest notes, oldest first, already cut to the wire limits.
    public var notes: [String]
    /// The mode it ran in. Resume runs in the mode set now, never this one.
    public var mode: String
    /// When the app last saw it running.
    public var at: Date

    public init(title: String, notes: [String], mode: String, at: Date) {
        self.title = title
        self.notes = Self.wire(notes)
        self.mode = mode
        self.at = at
    }

    /// What Resume sends as `resumed` (cut again: the file may have been edited).
    public var resumed: [String] { Self.wire(notes) }

    /// The last 10 notes, each cut to 300. A note that mentions a password
    /// or holds something key-like is left out.
    public static func wire(_ notes: [String]) -> [String] {
        notes.filter(ResumePolicy.storable).suffix(maxNotes).map { $0.prefixScalars(maxNoteChars) }
    }

    /// The popover's line for the offer.
    public var offerLine: String { "Compass was cut off while working on “\(title)”." }
}

/// Which task updates are kept for Resume: what memory would remember
/// (`MemoryPolicy`: a task the user started, active, Memory on, outside the
/// first-run dry run), unless the request mentions a password or holds
/// something key-like. A task the model added is never offered again.
public enum ResumePolicy {
    public static func tracks(_ t: TaskUpdated, memoryOn: Bool, firstRun: Bool) -> Bool {
        MemoryPolicy.remembers(t, memoryOn: memoryOn, firstRun: firstRun) && storable(t.title)
    }

    /// Resume sends the text again as it is, so a text memory would refuse or
    /// trim (`MemoryStore.clean`) is not kept at all.
    static func storable(_ text: String) -> Bool {
        MemoryStore.clean(text) != nil
            && !text.split(whereSeparator: \.isWhitespace).contains { MemoryStore.looksSecret(String($0)) }
    }
}

/// The task to offer again after a quit or a crash, next to the memory in
/// `~/.compass/resume.json` (folder 0700, file 0600, like `MemoryStore`).
///
/// Two slots: `running` is the user's task that is active now, and `offer` is
/// one that was cut off and waits for the user's Resume or Dismiss. A task
/// that ends leaves `running`; whatever is still there at the next launch or
/// brain session was cut off and becomes the offer. No file when both are empty.
public final class ResumeStore {
    public struct Contents: Codable, Equatable, Sendable {
        public var version = 1
        public var running: ResumeRecord?
        public var offer: ResumeRecord?
        public init() {}
        public var isEmpty: Bool { running == nil && offer == nil }
    }

    /// An offer older than this is deleted without asking.
    public static let maxAge: TimeInterval = 24 * 60 * 60

    /// nil keeps everything in memory only (tests, `--shot`, `--self-test`):
    /// nothing is read from or written to the user's folder.
    public let directory: URL?
    public var url: URL? { directory?.appendingPathComponent("resume.json") }
    public private(set) var contents = Contents()

    public init(directory: URL?) {
        self.directory = directory
        contents = load()
    }

    public func load() -> Contents {
        guard let url, let d = try? Data(contentsOf: url) else { return Contents() }
        return (try? JSONDecoder.memory.decode(Contents.self, from: d)) ?? Contents()
    }

    /// The user's task is running: keep it, with its notes so far.
    public func track(_ record: ResumeRecord) {
        guard contents.running != record else { return }
        contents.running = record
        try? save()
    }

    /// The running task ended (done, stopped, or the user stopped it).
    public func finish() {
        guard contents.running != nil else { return }
        contents.running = nil
        try? save()
    }

    /// Nothing is running in a new launch or a new brain session, so a task
    /// still in `running` was cut off: it becomes the offer (replacing an
    /// older one). Returns the offer, or nil when there is none or it is
    /// older than `maxAge`, in which case it is deleted.
    @discardableResult
    public func cutOff(now: Date = Date()) -> ResumeRecord? {
        var next = contents
        if let r = next.running {
            next.offer = r
            next.running = nil
        }
        if let o = next.offer, !Self.fresh(o, now: now) { next.offer = nil }
        if next != contents {
            contents = next
            try? save()
        }
        return contents.offer
    }

    /// The user answered the offer (Resume was sent, or Dismiss).
    public func dismiss() {
        guard contents.offer != nil else { return }
        contents.offer = nil
        try? save()
    }

    /// Memory was turned off or cleared: keep nothing.
    public func clear() {
        contents = Contents()
        try? save()
    }

    public static func fresh(_ r: ResumeRecord, now: Date) -> Bool { now.timeIntervalSince(r.at) < maxAge }

    /// Write with 0600 in a 0700 folder; refuses a folder another user owns
    /// or can write (the rules of `MemoryStore.save`). Empty: the file goes.
    public func save() throws {
        guard let directory, let url else { return }
        let fm = FileManager.default
        if contents.isEmpty {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        let owner = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        guard owner == getuid(), mode & 0o022 == 0 else { throw MemoryError.folderNotPrivate }
        let data = try JSONEncoder.memory.encode(contents)
        let tmp = directory.appendingPathComponent(".resume.json.tmp")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw MemoryError.writeFailed
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
